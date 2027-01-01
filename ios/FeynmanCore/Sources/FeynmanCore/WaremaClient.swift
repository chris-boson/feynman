import Foundation

/// Client for a Warema WMS WebControl pro hub, following the open source `pywmspro` library.
public actor WaremaClient {
    private enum ActionType { static let percentage = 0, rotation = 2, stop = 6 }
    private enum ActionPurpose { static let slatDrive = 2, slatRotate = 3, manualCommand = 12 }

    private static let busy = 0x50005
    // This hub claims ±127° but a raised blind rests at -75°. Home Assistant also calls the hub's limits wrong.
    private static let realAngles = -75...75
    public static let attempts = 4

    private let host: String
    private let send: HTTPSend
    private let retryDelay: Duration
    // The hub handles one request at a time.
    private let requests = OneAtATime()
    /// The latest moves and reads with the hub's own answers, to find out why a blind doesn't move.
    public private(set) var log: [String] = []

    public init(host: String, send: @escaping HTTPSend = HTTP.live, retryDelay: Duration = .seconds(1)) {
        self.host = host
        self.send = send
        self.retryDelay = retryDelay
    }

    public func blinds(attempts: Int = WaremaClient.attempts) async throws -> [Blind] {
        let config = try await command("getConfiguration", isRead: true, attempts: attempts)
        guard let destinations = config["destinations"] as? [[String: Any]] else { throw DeviceError.unexpectedResponse }
        let rooms = config["rooms"] as? [[String: Any]] ?? []

        return destinations.compactMap { destination in
            guard let id = destination["id"] as? Int, let actions = destination["actions"] as? [[String: Any]] else { return nil }
            func action(_ purpose: Int, _ type: Int) -> [String: Any]? {
                actions.first { $0["actionDescription"] as? Int == purpose && $0["actionType"] as? Int == type }
            }
            guard let drive = action(ActionPurpose.slatDrive, ActionType.percentage)?["id"] as? Int else { return nil }

            var slats: Blind.Slats?
            if let rotate = action(ActionPurpose.slatRotate, ActionType.rotation), let actionId = rotate["id"] as? Int,
               let low = rotate["minValue"] as? Int, let high = rotate["maxValue"] as? Int, low < high {
                let angles = (low...high).clamped(to: Self.realAngles)
                slats = Blind.Slats(actionId: actionId, minAngle: angles.lowerBound, maxAngle: angles.upperBound)
            }
            let names = destination["names"] as? [String] ?? []
            return Blind(
                id: id,
                name: names.first { !$0.isEmpty } ?? "Blind \(id)",
                room: rooms.first { ($0["destinations"] as? [Int])?.contains(id) == true }?["name"] as? String,
                slats: slats,
                driveActionId: drive,
                stopActionId: action(ActionPurpose.manualCommand, ActionType.stop)?["id"] as? Int
            )
        }
    }

    public func state(of blind: Blind, attempts: Int = WaremaClient.attempts) async throws -> BlindState {
        let status = try await command("getStatus", ["destinations": [blind.id]], isRead: true, attempts: attempts)
        let details = status["details"] as? [[String: Any]] ?? []
        guard let data = details.first(where: { $0["destinationId"] as? Int == blind.id })?["data"] as? [String: Any] else {
            throw DeviceError.unexpectedResponse
        }
        let products = data["productData"] as? [[String: Any]] ?? []
        func value(_ actionId: Int?, _ key: String) -> Double? {
            let product = products.first { $0["actionId"] as? Int == actionId }
            return ((product?["value"] as? [String: Any])?[key] as? NSNumber)?.doubleValue
        }
        return BlindState(
            height: value(blind.driveActionId, "percentage"),
            slatAngle: value(blind.slats?.actionId, "rotation"),
            isBlocked: data["blocking"] as? Bool ?? false,
            isOutOfReach: data["heartbeatError"] as? Bool ?? false
        )
    }

    /// Moves the blind. Call this only for something the user just asked for.
    public func move(_ blind: Blind, to target: BlindTarget) async throws {
        var actions: [[String: Any]] = []
        if let height = target.height {
            actions.append(action(blind, blind.driveActionId, ["percentage": min(max(height, 0), 100)]))
        }
        if let angle = target.slatAngle, let slats = blind.slats {
            actions.append(action(blind, slats.actionId, ["rotation": min(max(angle, slats.minAngle), slats.maxAngle)]))
        }
        guard !actions.isEmpty else { return }
        try await act(actions)
    }

    public func stop(_ blind: Blind) async throws {
        guard let stop = blind.stopActionId else { return }
        try await act([action(blind, stop, [:])])
    }

    private func act(_ actions: [[String: Any]]) async throws {
        // Type 1 asks for a detailed answer; type 0 only says that the hub took the command.
        let answer = try await command("action", ["responseType": 1, "actions": actions], isRead: false, timeout: 15)
        if let status = answer["status"] as? Int, status != 0 { throw DeviceError.refused(status) }
    }

    private func remember(_ body: [String: Any], _ outcome: String, _ took: Duration) {
        let subject = body["actions"] ?? body["destinations"] ?? []
        let json = (try? JSONSerialization.data(withJSONObject: subject, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) }
        log.append("\(Date.now.formatted(date: .omitted, time: .standard)) \(body["command"] ?? "") \(json ?? "") → \(Self.seconds(took)): \(outcome.prefix(600))")
        if log.count > 60 { log.removeFirst() }
    }

    private static func seconds(_ duration: Duration) -> String {
        let (seconds, attoseconds) = duration.components
        return String(format: "%.1f s", Double(seconds) + Double(attoseconds) / 1e18)
    }

    private func action(_ blind: Blind, _ id: Int, _ parameters: [String: Any]) -> [String: Any] {
        ["destinationId": blind.id, "actionId": id, "parameters": parameters]
    }

    /// A move whose answer got lost may have started, so moves are repeated only when the hub was busy.
    /// Reads are repeated after any error: the hub often refuses one (0x50004) and answers the next.
    private func command(_ name: String, _ fields: [String: Any] = [:], isRead: Bool, attempts: Int = WaremaClient.attempts, timeout: TimeInterval = 5) async throws -> [String: Any] {
        var body: [String: Any] = ["protocolVersion": "1.0", "command": name, "source": 2]
        body.merge(fields) { $1 }
        var request = URLRequest(url: try HTTP.url(host: host, path: "/commonCommand"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        for attempt in 1... {
            let isLast = attempt >= attempts
            var took = Duration.zero
            do {
                let (answer, duration) = try await requests.run { [send, request] () -> (Result<Data, Error>, Duration) in
                    let start = ContinuousClock.now
                    do {
                        let data = try await HTTP.load(request, using: send)
                        return (.success(data), start.duration(to: .now))
                    } catch {
                        return (.failure(error), start.duration(to: .now))
                    }
                }
                took = duration
                let data = try answer.get()
                // The configuration is long and says nothing about the radio, only how quick the hub itself is.
                remember(body, name == "getConfiguration" ? "\(data.count) bytes" : String(decoding: data, as: UTF8.self), took)
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw DeviceError.unexpectedResponse
                }
                guard let errors = json["errors"] as? [Any], !errors.isEmpty else { return json }
                let code = errors.first as? Int ?? 0
                throw DeviceError.refused(code)
            } catch let error as DeviceError {
                if case .refused = error {} else { remember(body, error.localizedDescription, took) }
                let canRetry = isRead && error != .invalidHost || error == .refused(Self.busy)
                if isLast || !canRetry { throw error }
            }
            try await Task.sleep(for: retryDelay)
        }
        throw DeviceError.unreachable
    }
}
