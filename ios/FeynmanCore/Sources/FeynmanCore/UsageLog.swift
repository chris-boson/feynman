import Foundation

/// The router's data counters over time. It only knows their current values, so this is the only history.
public struct UsageLog: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public let time: Date
        public let used: Double?
        public let devices: [String: Double]
    }

    public struct Point: Equatable, Sendable, Identifiable {
        public let time: Date
        public let bytes: Double
        public var id: Date { time }
    }

    public private(set) var rows: [Row] = []
    /// The latest names of the devices, by their key.
    public private(set) var names: [String: [String]] = [:]

    public init() {}

    /// Keeps about one row an hour, and always the latest. Returns whether anything changed.
    public mutating func add(_ report: RouterReport, at time: Date) -> Bool {
        let devices = report.devices ?? []
        guard report.used != nil || !devices.isEmpty, time > rows.last?.time ?? .distantPast else { return false }
        let row = Row(time: time, used: report.used, devices: Dictionary(devices.map { ($0.key, $0.total) }, uniquingKeysWith: +))
        for device in devices where !device.names.isEmpty { names[device.key] = device.names }
        // A row before a restart holds the last that is known of the old counters.
        if rows.count > 1, time.timeIntervalSince(rows[rows.count - 2].time) < 3600, let last = rows.last, !row.startedAgain(since: last) {
            rows.removeLast()
        }
        rows.append(row)
        return true
    }

    /// What was used since the first reading, for one device or in total.
    public func curve(of device: String? = nil) -> [Point] {
        var points: [Point] = []
        var before: Double?
        for row in rows {
            guard let count = device.map({ row.devices[$0] }) ?? row.used else { continue }
            // A lower value means that the router started again from zero.
            let added = before.map { count >= $0 ? count - $0 : count } ?? 0
            points.append(Point(time: row.time, bytes: (points.last?.bytes ?? 0) + added))
            before = count
        }
        return points
    }

    /// Nil if there is no log yet. One that can't be read is an error, or the next row would overwrite it.
    public static func load(_ file: URL) throws -> UsageLog? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(UsageLog.self, from: Data(contentsOf: file))
    }

    public func save(_ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}

private extension UsageLog.Row {
    func startedAgain(since last: UsageLog.Row) -> Bool {
        if let used, let before = last.used, used < before { return true }
        return last.devices.contains { key, count in devices[key].map { $0 < count } ?? true }
    }
}
