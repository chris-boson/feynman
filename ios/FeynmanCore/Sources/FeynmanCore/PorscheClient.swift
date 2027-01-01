import Foundation

/// What the car last told Porsche. While it sleeps, that can be hours old.
public struct CarState: Codable, Equatable, Sendable {
    public enum Plug: Equatable, Sendable { case charging, waiting, full, connected, unplugged, failed, unknown }

    public var batteryPercent: Double?
    public var rangeKm: Double?
    public var targetPercent: Int?
    /// Porsche's own word, such as CHARGING.
    public var status: String?
    public var mode: String?
    public var chargingKW: Double?
    public var reportedAt: Date?
    /// Older cars keep the target in charging profiles, which this app can't change.
    public var canChangeTarget = false
    /// Porsche's names of the commands that this car accepts at the moment. Nil in a copy from an older version of the app, which didn't ask.
    public var offers: Set<String>?
    /// Porsche's own word, such as HEATING.
    public var climate: String?
    public var climateTargetC: Double?
    public var climateMinutesLeft: Double?
    public var coldestC: Double?
    public var warmestC: Double?
    public var isLocked: Bool?
    public var openParts: [String]?
    public var tires: [Tire]?
    public var odometerKm: Double?
    public var serviceKm: Double?
    public var serviceDays: Double?

    public struct Tire: Codable, Equatable, Sendable {
        public let name: String
        public let bar: Double
        /// From what it should be.
        public let difference: Double?
        /// The same tolerance as in the library that reads this interface.
        public var isOff: Bool { abs(difference ?? 0) > 0.3 }
    }

    public init() {}

    /// Used where the car names no limits of its own.
    static let climateLimits = 15.5...30.0
    public var climateRange: ClosedRange<Double> {
        let low = (coldestC ?? 16).rounded(.up), high = (warmestC ?? 28).rounded(.down)
        return low <= high ? max(low, 16)...max(min(high, 30), max(low, 16)) : 16...28
    }

    public func offers(_ command: CarCommand) -> Bool { offers?.contains(command.key) == true }

    public var isClimateOn: Bool { ["HEATING", "COOLING", "ON"].contains(climate) }
    /// It charges at once, whatever its timetable says.
    public var chargesDirectly: Bool { mode == "DIRECT" }

    public var plug: Plug {
        switch status {
        case "CHARGING", "INSTANT_CHARGING", "INITIALISING": .charging
        case "CHARGING_PAUSED": .waiting
        case "CHARGING_COMPLETED": .full
        case "NOT_CHARGING": .connected
        case "NOT_PLUGGED": .unplugged
        case "CHARGING_ERROR": .failed
        default: .unknown
        }
    }

    /// The car decides by its own timetable when to charge.
    public var hasSchedule: Bool { mode?.hasSuffix("DEPARTURE") == true }

    init(overview: [String: Any]) {
        var values: [String: [String: Any]] = [:]
        for item in overview["measurements"] as? [[String: Any]] ?? [] {
            guard let key = item["key"] as? String, let value = item["value"] as? [String: Any],
                  (item["status"] as? [String: Any])?["isEnabled"] as? Bool != false else { continue }
            values[key] = value
        }
        func number(_ key: String, _ field: String) -> Double? { (values[key]?[field] as? NSNumber)?.doubleValue }
        let summary = values["CHARGING_SUMMARY"] ?? [:]
        batteryPercent = number("BATTERY_LEVEL", "percent")
        rangeKm = number("E_RANGE", "kilometers")
        let target = number("CHARGING_SUMMARY", "targetSoC")
            ?? ((summary["chargingProfile"] as? [String: Any])?["minSoC"] as? NSNumber)?.doubleValue
            ?? number("CHARGING_SETTINGS", "targetSoc")
        targetPercent = target.map { Int($0.rounded()) }
        status = summary["status"] as? String
        mode = summary["mode"] as? String
        // Newer cars leave the second one at 0.
        chargingKW = number("CHARGING_RATE", "chargingPowerkW") ?? number("CHARGING_RATE", "chargingPower")
        reportedAt = (values["GLOBAL_TIMESTAMP"]?["timestamp"] as? String).flatMap(Self.date)
        canChangeTarget = values["DEPARTURES"] != nil || values["CHARGING_SETTINGS"] != nil

        climate = values["HVAC_SUMMARY"]?["status"] as? String
        climateTargetC = number("HVAC_SUMMARY", "targetTemperature").map { $0 - 273.15 }
        climateMinutesLeft = number("HVAC_SUMMARY", "remainingTime")
        isLocked = values["LOCK_STATE_VEHICLE"]?["isLocked"] as? Bool
        let parts = Self.parts.filter { values[$0.key] != nil }
        openParts = parts.isEmpty ? nil : parts.filter { values[$0.key]?["isOpen"] as? Bool == true }.map { $0.name }
        let tires = Self.tireNames.compactMap { key, name in
            number(key, "actualPressureBar").map { Tire(name: name, bar: $0, difference: number(key, "differenceBar")) }
        }
        self.tires = tires.isEmpty ? nil : tires
        odometerKm = number("MILEAGE", "kilometers")
        serviceKm = number("MAIN_SERVICE_RANGE", "kilometers")
        serviceDays = number("MAIN_SERVICE_TIME", "days")

        let commands = overview["commands"] as? [[String: Any]] ?? []
        let enabled = commands.filter { ($0["status"] as? [String: Any])?["isEnabled"] as? Bool ?? $0["isEnabled"] as? Bool != false }
        offers = Set(enabled.compactMap { $0["key"] as? String })
        let limits = enabled.first { $0["key"] as? String == "REMOTE_CLIMATIZER_START" }?["metadata"] as? [String: Any]
        coldestC = (limits?["minTemperature"] as? NSNumber).map(Self.celsius)
        warmestC = (limits?["maxTemperature"] as? NSNumber).map(Self.celsius)
    }

    /// Without what floating point adds, because limits are compared.
    private static func celsius(_ kelvin: NSNumber) -> Double { ((kelvin.doubleValue - 273.15) * 100).rounded() / 100 }

    static let parts: [(key: String, name: String)] = [
        ("OPEN_STATE_DOOR_FRONT_LEFT", "front left door"), ("OPEN_STATE_DOOR_FRONT_RIGHT", "front right door"),
        ("OPEN_STATE_DOOR_REAR_LEFT", "rear left door"), ("OPEN_STATE_DOOR_REAR_RIGHT", "rear right door"),
        ("OPEN_STATE_LID_FRONT", "front lid"), ("OPEN_STATE_LID_REAR", "tailgate"), ("OPEN_STATE_SUNROOF", "sunroof"),
        ("OPEN_STATE_WINDOW_FRONT_LEFT", "front left window"), ("OPEN_STATE_WINDOW_FRONT_RIGHT", "front right window"),
        ("OPEN_STATE_WINDOW_REAR_LEFT", "rear left window"), ("OPEN_STATE_WINDOW_REAR_RIGHT", "rear right window"),
    ]
    static let tireNames: [(key: String, name: String)] = [
        ("TIRE_PRESSURE_FRONT_LEFT", "Front left"), ("TIRE_PRESSURE_FRONT_RIGHT", "Front right"),
        ("TIRE_PRESSURE_REAR_LEFT", "Rear left"), ("TIRE_PRESSURE_REAR_RIGHT", "Rear right"),
    ]

    private static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}

/// Reads Porsche's stored copy, which doesn't wake the car, and sends the car a command when asked.
public actor PorscheClient {
    public static let targets = 25...100
    /// Porsche blocks clients for a while that ask more often.
    public static let interval: TimeInterval = 32 * 60

    private static let measurements = [
        "BATTERY_LEVEL", "E_RANGE", "CHARGING_SUMMARY", "CHARGING_RATE", "CHARGING_SETTINGS", "DEPARTURES", "GLOBAL_TIMESTAMP",
        "HVAC_SUMMARY", "LOCK_STATE_VEHICLE", "MILEAGE", "MAIN_SERVICE_RANGE", "MAIN_SERVICE_TIME",
    ] + CarState.parts.map { $0.key } + CarState.tireNames.map { $0.key }

    private let send: PorscheSend
    private let sleep: @Sendable (Duration) async throws -> Void
    private let keep: @Sendable (String) -> Void
    private var refreshToken: String
    private var token: OAuthToken?
    private var refreshing: Task<OAuthToken, Error>?
    private var vin: String?

    /// - Parameter keep: stores a new refresh token, because Porsche may replace it every time.
    public init(
        refreshToken: String, token: OAuthToken? = nil, send: @escaping PorscheSend = Porsche.live(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        keep: @escaping @Sendable (String) -> Void
    ) {
        self.refreshToken = refreshToken
        self.token = token
        self.send = send
        self.sleep = sleep
        self.keep = keep
    }

    public func car() async throws -> CarState {
        let query = (Self.measurements.map { "mf=\($0)" } + CarCommand.keys.map { "cf=\($0)" }).joined(separator: "&")
        guard let overview = try await load("/\(try await identity())?\(query)") as? [String: Any] else { throw PorscheError.unexpected(200) }
        return CarState(overview: overview)
    }

    /// Returns once the car has confirmed it.
    public func perform(_ command: CarCommand) async throws {
        guard let payload = command.payload else { throw PorscheError.refused }
        let path = "/\(try await identity())/commands"
        let body: [String: Any] = ["key": command.key, "payload": payload]
        var answer = Self.command(try await load(path, body: JSONSerialization.data(withJSONObject: body)))
        if answer.result == "PERFORMED" { return }
        guard let id = answer.id else { throw answer.result == "ERROR" ? PorscheError.refused : .unconfirmed }
        for _ in 0..<120 {
            if answer.result == "PERFORMED" { return }
            if answer.result == "ERROR" { throw PorscheError.refused }
            try await sleep(.seconds(2))
            do {
                answer.result = Self.command(try await load("\(path)/\(OAuth.escaped(id))")).result
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // It was sent, so it may still arrive.
                throw PorscheError.unconfirmed
            }
        }
        throw PorscheError.unconfirmed
    }

    private static func command(_ answer: Any) -> (id: String?, result: String?) {
        let status = (answer as? [String: Any])?["status"] as? [String: Any]
        return (status?["id"] as? String, status?["result"] as? String)
    }

    private func identity() async throws -> String {
        if let vin { return vin }
        let cars = try await load("") as? [[String: Any]] ?? []
        let electric = cars.first { ($0["modelType"] as? [String: Any])?["engine"] as? String == "BEV" }
        guard let found = (electric ?? cars.first)?["vin"] as? String else { throw PorscheError.noCar }
        let path = OAuth.escaped(found)
        vin = path
        return path
    }

    private func load(_ path: String, body: Data? = nil) async throws -> Any {
        var (data, response) = try await attempt(path, body)
        if response.statusCode == 401 {
            token = nil
            (data, response) = try await attempt(path, body)
        }
        switch response.statusCode {
        case 200..<300: break
        case 401, 403: throw PorscheError.signedOut
        case 405: throw PorscheError.remoteAccessOff
        case 408: throw PorscheError.carUnavailable
        case 429: throw PorscheError.tooManyRequests
        default: throw PorscheError.unexpected(response.statusCode)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) else { throw PorscheError.unexpected(response.statusCode) }
        return object
    }

    private func attempt(_ path: String, _ body: Data?) async throws -> (Data, HTTPURLResponse) {
        let access = try await accessToken()
        var request = Porsche.request(URL(string: Porsche.api + path)!)
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return try await Porsche.perform(request, send)
    }

    private func accessToken() async throws -> String {
        if let token, token.expires.timeIntervalSinceNow > 60 { return token.access }
        if let refreshing { return try await refreshing.value.access }
        // On its own, because a cancelled request could lose the new token after Porsche has dropped the old one.
        let task = Task { try await refresh() }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value.access
    }

    private func refresh() async throws -> OAuthToken {
        let form = ["client_id": Porsche.clientID, "grant_type": "refresh_token", "refresh_token": refreshToken]
        let (data, response) = try await Porsche.perform(Porsche.request(URL(string: "https://\(Porsche.loginHost)/oauth/token")!, form: form), send)
        switch response.statusCode {
        case 200: break
        case 400, 401, 403: throw PorscheError.signedOut
        case 429: throw PorscheError.tooManyRequests
        default: throw PorscheError.unexpected(response.statusCode)
        }
        guard let new = OAuthToken(data, previous: refreshToken, now: .now) else { throw PorscheError.unexpected(200) }
        if new.refresh != refreshToken {
            refreshToken = new.refresh
            keep(new.refresh)
        }
        token = new
        return new
    }
}
