import CryptoKit
import Foundation

/// A script in the owner's Google account that merges what it gets into files on their Drive.
public struct BackupTarget: Equatable, Sendable {
    public var address: String
    public var key: String

    public init(address: String = "", key: String = "") {
        self.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isConfigured: Bool { !address.isEmpty && !key.isEmpty }
}

public enum BackupError: Error, Equatable, LocalizedError {
    case invalidAddress, unreachable, refused(String), unexpectedAnswer

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: "The backup address has to start with https://."
        case .unreachable: "The backup can't be reached. Are you online?"
        case .refused(let reason): "The backup was refused: \(reason)"
        case .unexpectedAnswer: "The backup address gave an unexpected answer. Check it in the settings."
        }
    }
}

/// Sends finished days, and remembers which ones have arrived. Sending a day twice is harmless.
public actor Backup {
    private struct State: Codable {
        var address = ""
        var sent: Set<LocalDay> = []
        var last: Date?
        /// The oil log's revision that has arrived.
        var oil: Int?
        /// The time of the boiler's last row that has arrived.
        var boiler: Double?
        /// Which of my-PV's values have arrived: the set, and its last quarter hour.
        var rodSet: String?
        var rod: Int?
        /// The weather's last quarter hour that has arrived.
        var weather: Int?
        /// The time of the router's last reading that has arrived.
        var usage: Date?
    }

    // The script takes about a month at a time.
    private static let batch = 28
    private static let boilerBatch = 1000
    private static let quarterBatch = 2800
    // Each reading has a row for every device.
    private static let usageBatch = 50

    private let file: URL
    private let send: HTTPSend
    private var state: State

    /// When the last days arrived.
    public var last: Date? { state.last }

    public init(directory: URL, send: @escaping HTTPSend = HTTP.live) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appending(path: "backup.json")
        self.send = send
        state = (try? JSONDecoder().decode(State.self, from: Data(contentsOf: file))) ?? State()
    }

    /// - Parameter rows: a day's log, or nil if only its totals are known.
    public func run(_ days: [EnergyDay], to target: BackupTarget, rows: @Sendable (LocalDay) async -> [LogRow]?) async throws {
        let url = try open(target)
        let missing = days.filter { !state.sent.contains($0.day) }.sorted { $0.day < $1.day }
        for start in stride(from: 0, to: missing.count, by: Self.batch) {
            try Task.checkCancellation()
            let batch = missing[start..<min(start + Self.batch, missing.count)]
            var log: [[Double?]] = []
            for day in batch { log += (await rows(day.day) ?? []).map(\.packed) }
            if !log.isEmpty { try await post(Body(key: target.key, kind: "energy", rows: log), url) }
            try await post(Body(key: target.key, kind: "days", rows: batch.map(DayRow.init)), url)
            state.sent.formUnion(batch.map(\.day))
            state.last = .now
            try save()
        }
    }

    /// Entries can change, so the whole log goes each time. The script refuses one that is older than its own.
    public func run(_ log: OilLog, to target: BackupTarget) async throws {
        let url = try open(target)
        guard state.oil != log.revision, !log.entries.isEmpty else { return }
        try await post(Body(key: target.key, kind: "oil", install: log.install, revision: log.revision, rows: log.entries.map(OilRow.init)), url)
        state.oil = log.revision
        state.last = .now
        try save()
    }

    public func run(_ log: BoilerLog, to target: BackupTarget) async throws {
        let url = try open(target)
        let missing = log.rows.filter { $0.time > state.boiler ?? 0 }
        try await deliver(missing, as: "boiler", by: Self.boilerBatch, target.key, url, marking: \.boiler, at: \.time) { row -> [[Double?]] in
            [[row.time * 1000, row.hours, row.starts, row.temperatureC]]
        }
    }

    /// The heating rod's quarter hours as my-PV measured them. A new build brings more of them, and then all go again.
    public func run(_ rod: RodSeries, to target: BackupTarget) async throws {
        let url = try open(target)
        let slots = (rod.first..<rod.end).filter { rod[$0] != nil }
        guard let first = slots.first, let last = slots.last else { return }
        let set = "\(first) \(last) \(slots.count)"
        if state.rodSet != set {
            state.rodSet = set
            state.rod = nil
        }
        let missing = slots.filter { $0 > state.rod ?? Int.min }
        try await deliver(missing, as: "rod", by: Self.quarterBatch, target.key, url, marking: \.rod, at: { $0 }) { slot -> [[Double?]] in
            [[Double(slot) * RodSeries.length * 1000, rod[slot]?.wattHours, rod[slot]?.waterC]]
        }
    }

    public func run(weather: AirSeries, to target: BackupTarget) async throws {
        let url = try open(target)
        // The last quarter may still be going on.
        let missing = weather.slots.enumerated().dropLast().map { (slot: weather.first + $0, values: $1) }.filter {
            $0.slot > state.weather ?? Int.min && any($0.values .== $0.values)
        }
        try await deliver(missing, as: "weather", by: Self.quarterBatch, target.key, url, marking: \.weather, at: { $0.slot }) { quarter -> [[Double?]] in
            let order: [WeatherMetric] = [.wind, .light, .temperature, .rain]
            let values: [Double?] = order.map { metric in
                let value = Double(quarter.values[metric.rawValue])
                return value.isNaN ? nil : (value * 100).rounded() / 100
            }
            return [[Double(quarter.slot * AirSeries.step) * 1000] + values]
        }
    }

    /// The router's counters, which start from zero whenever it restarts.
    public func run(_ log: UsageLog, to target: BackupTarget) async throws {
        let url = try open(target)
        let missing = log.rows.filter { $0.time > state.usage ?? .distantPast }
        try await deliver(missing, as: "usage", by: Self.usageBatch, target.key, url, marking: \.usage, at: \.time) { row -> [UsageRow] in
            let time = (row.time.timeIntervalSince1970 * 1000).rounded()
            let total = row.used.map { [UsageRow(time: time, device: "total", bytes: $0, names: "")] } ?? []
            return total + row.devices.sorted { $0.key < $1.key }.map { key, bytes in
                UsageRow(time: time, device: Self.alias(key, target.key), bytes: bytes, names: (log.names[key] ?? []).joined(separator: " + "))
            }
        }
    }

    /// Tells devices apart, because the hardware address must not leave the phone. A new install gives the same ones.
    private static func alias(_ address: String, _ secret: String) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: Data(address.utf8), using: SymmetricKey(data: Data(secret.utf8)))
        return code.prefix(4).map { String(format: "%02x", $0) }.joined()
    }

    /// Sends in batches, and remembers after each one how far it came.
    private func deliver<Item, Row: Encodable, Mark>(
        _ items: [Item], as kind: String, by size: Int, _ key: String, _ url: URL,
        marking mark: WritableKeyPath<State, Mark?>, at place: (Item) -> Mark, rows: (Item) -> [Row]
    ) async throws {
        for start in stride(from: 0, to: items.count, by: size) {
            try Task.checkCancellation()
            let batch = items[start..<min(start + size, items.count)]
            try await post(Body(key: key, kind: kind, rows: batch.flatMap(rows)), url)
            state[keyPath: mark] = batch.last.map(place)
            state.last = .now
            try save()
        }
    }

    private func open(_ target: BackupTarget) throws -> URL {
        guard let url = URL(string: target.address), url.scheme == "https", url.host != nil else { throw BackupError.invalidAddress }
        if state.address != target.address { state = State(address: target.address) }
        return url
    }

    private func save() throws { try JSONEncoder().encode(state).write(to: file, options: .atomic) }

    private struct UsageRow: Encodable {
        let time: Double
        let device: String
        let bytes: Double
        let names: String

        func encode(to encoder: Encoder) throws {
            var row = encoder.unkeyedContainer()
            try row.encode(time)
            try row.encode(device)
            try row.encode(bytes)
            try row.encode(names)
        }
    }

    private struct OilRow: Encodable {
        let entry: OilEntry

        func encode(to encoder: Encoder) throws {
            var row = encoder.unkeyedContainer()
            try row.encode(entry.id)
            try row.encode(entry.day)
            try row.encode(entry.kind)
            try row.encode(entry.litres)
            try row.encode(entry.note)
        }
    }

    /// The day's name, then its watt-hours.
    private struct DayRow: Encodable {
        let day: EnergyDay

        init(_ day: EnergyDay) { self.day = day }

        func encode(to encoder: Encoder) throws {
            var row = encoder.unkeyedContainer()
            try row.encode(day.day)
            let amounts = day.amounts
            // Of the totals, these two only cover what the house used.
            let bought = day.isTotal ? nil : amounts.bought, batteryOut = day.isTotal ? nil : amounts.batteryOut
            let values: [Double?] = [
                amounts.solar, amounts.house, amounts.houseFromSolar, amounts.houseFromBattery, amounts.houseFromGrid,
                bought, amounts.fedIn, amounts.batteryIn, batteryOut,
            ]
            for value in values { try row.encode(value.map { $0.rounded() }) }
        }
    }

    private struct Body<Row: Encodable>: Encodable {
        let key: String
        let kind: String
        var install: String?
        var revision: Int?
        let rows: [Row]
    }

    private struct Answer: Decodable {
        let ok: Bool
        let error: String?
    }

    private func post<Row: Encodable>(_ body: Body<Row>, _ url: URL) async throws {
        // Google's script needs a while to merge a month.
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let answer: Answer
        do {
            answer = try HTTP.decode(Answer.self, from: await HTTP.load(request, using: send))
        } catch DeviceError.unreachable {
            throw BackupError.unreachable
        } catch is DeviceError {
            throw BackupError.unexpectedAnswer
        }
        if !answer.ok { throw BackupError.refused(answer.error ?? "no reason given") }
    }
}
