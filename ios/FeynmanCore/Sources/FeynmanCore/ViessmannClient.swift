import Foundation

public enum BoilerMode: String, Codable, Sendable, CaseIterable {
    case normal = "heating"
    case standby
}

/// What the boiler last told Viessmann.
public struct BoilerState: Codable, Equatable, Sendable {
    /// Viessmann's own word, because the boiler has more modes than the app switches between.
    public var modeName: String?
    /// The modes that the boiler accepts right now.
    public var choices: [BoilerMode] = []
    public var temperatureC: Double?
    /// Running totals since the boiler was built. Viessmann keeps no history of them.
    public var burnerHours: Double?
    public var burnerStarts: Double?

    public init() {}

    public var mode: BoilerMode? { modeName.flatMap(BoilerMode.init) }
}

/// Reads the boiler and switches it between normal and standby when asked. It sends no other commands.
public actor ViessmannClient {
    private struct Snapshot {
        var state = BoilerState()
        var command: URL?
    }

    private static let modeFeature = "heating.circuits.0.operating.modes.active"

    private let clientID: String
    private let send: HTTPSend
    private let sleep: @Sendable (Duration) async throws -> Void
    private let keep: @Sendable (String) -> Void
    private var refreshToken: String
    private var token: OAuthToken?
    private var refreshing: Task<OAuthToken, Error>?
    private var device: String?

    /// - Parameter keep: stores a new refresh token, in case Viessmann replaces it.
    public init(
        clientID: String, refreshToken: String, token: OAuthToken? = nil, send: @escaping HTTPSend = HTTP.live,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        keep: @escaping @Sendable (String) -> Void
    ) {
        self.clientID = clientID
        self.refreshToken = refreshToken
        self.token = token
        self.send = send
        self.sleep = sleep
        self.keep = keep
    }

    public func boiler() async throws -> BoilerState { try await snapshot().state }

    /// Returns what the boiler reports once it has changed.
    public func setMode(_ mode: BoilerMode) async throws -> BoilerState {
        let before = try await snapshot()
        if before.state.mode == mode { return before.state }
        guard before.state.choices.contains(mode), let command = before.command else { throw ViessmannError.cannotSwitch }
        do {
            _ = try await load(command, body: JSONEncoder().encode(["mode": mode.rawValue]))
        } catch ViessmannError.unreachable {
            // The answer got lost, so it may still have arrived.
            throw ViessmannError.unconfirmed
        } catch ViessmannError.unexpected(let status) where (400..<500).contains(status) {
            throw ViessmannError.refused
        }
        // The boiler tells the cloud with a delay.
        for _ in 0..<18 {
            try await sleep(.seconds(10))
            do {
                let state = try await snapshot().state
                if state.mode == mode { return state }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }
        throw ViessmannError.unconfirmed
    }

    private func snapshot() async throws -> Snapshot {
        let path = "\(Viessmann.api)/features/installations/\(try await identity())/features"
        let answer = try await load(URL(string: path)!) as? [String: Any]
        guard let features = answer?["data"] as? [[String: Any]] else { throw ViessmannError.unexpected(200) }
        func feature(_ name: String) -> [String: Any]? { features.first { $0["feature"] as? String == name } }
        func value(_ name: String, _ property: String = "value") -> Any? {
            ((feature(name)?["properties"] as? [String: Any])?[property] as? [String: Any])?["value"]
        }

        var result = Snapshot()
        result.state.modeName = value(Self.modeFeature) as? String
        result.state.temperatureC = (value("heating.boiler.sensors.temperature.main") as? NSNumber)?.doubleValue
        result.state.burnerHours = (value("heating.burners.0.statistics", "hours") as? NSNumber)?.doubleValue
        result.state.burnerStarts = (value("heating.burners.0.statistics", "starts") as? NSNumber)?.doubleValue
        if let command = (feature(Self.modeFeature)?["commands"] as? [String: Any])?["setMode"] as? [String: Any], command["isExecutable"] as? Bool == true {
            let constraints = ((command["params"] as? [String: Any])?["mode"] as? [String: Any])?["constraints"] as? [String: Any]
            // Not the address in the answer: it may name another host, and the token must not go there.
            result.command = URL(string: "\(path)/\(Self.modeFeature)/commands/setMode")
            result.state.choices = (constraints?["enum"] as? [String] ?? []).compactMap(BoilerMode.init)
        }
        return result
    }

    private func identity() async throws -> String {
        if let device { return device }
        let answer = try await load(URL(string: "\(Viessmann.api)/equipment/installations?includeGateways=true")!) as? [String: Any]
        for installation in answer?["data"] as? [[String: Any]] ?? [] {
            guard let id = (installation["id"] as? NSNumber)?.stringValue,
                  let serial = (installation["gateways"] as? [[String: Any]])?.first?["serial"] as? String else { continue }
            let path = "\(id)/gateways/\(OAuth.escaped(serial))/devices/0"
            device = path
            return path
        }
        throw ViessmannError.noBoiler
    }

    private func load(_ url: URL, body: Data? = nil) async throws -> Any {
        var (data, status) = try await attempt(url, body)
        if status == 401 {
            token = nil
            (data, status) = try await attempt(url, body)
        }
        let object = try? JSONSerialization.jsonObject(with: data)
        if (object as? [String: Any])?["errorType"] as? String == "DEVICE_COMMUNICATION_ERROR" { throw ViessmannError.boilerOffline }
        switch status {
        case 200..<300: return object ?? [String: Any]()
        case 401: throw ViessmannError.signedOut
        case 429: throw ViessmannError.tooManyRequests
        default: throw ViessmannError.unexpected(status)
        }
    }

    private func attempt(_ url: URL, _ body: Data?) async throws -> (Data, Int) {
        let access = try await accessToken()
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return try await Viessmann.perform(request, send)
    }

    private func accessToken() async throws -> String {
        if let token, token.expires.timeIntervalSinceNow > 60 { return token.access }
        if let refreshing { return try await refreshing.value.access }
        // On its own, because a cancelled request could lose a new token after Viessmann has dropped the old one.
        let task = Task { try await refresh() }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value.access
    }

    private func refresh() async throws -> OAuthToken {
        let form = ["grant_type": "refresh_token", "client_id": clientID, "refresh_token": refreshToken]
        guard let new = try await Viessmann.token(form, previous: refreshToken, send) else { throw ViessmannError.signedOut }
        if new.refresh != refreshToken {
            refreshToken = new.refresh
            keep(new.refresh)
        }
        token = new
        return new
    }
}
