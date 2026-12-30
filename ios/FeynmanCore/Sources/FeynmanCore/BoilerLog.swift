import Foundation

/// The burner's running totals over time. Nothing else keeps them.
public struct BoilerLog: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public let time: Double
        public let hours: Double?
        public let starts: Double?
        public let temperatureC: Double?
    }

    public private(set) var rows: [Row] = []

    public init() {}

    /// Keeps at most one row an hour. Returns whether this one was kept.
    public mutating func add(_ state: BoilerState, at date: Date) -> Bool {
        let time = date.timeIntervalSince1970.rounded()
        guard state.burnerHours != nil || state.burnerStarts != nil, time - (rows.last?.time ?? -.infinity) >= 3600 else { return false }
        rows.append(Row(time: time, hours: state.burnerHours, starts: state.burnerStarts, temperatureC: state.temperatureC))
        return true
    }

    /// Nil if there is no log yet. One that can't be read is an error, or the next row would overwrite it.
    public static func load(_ file: URL) throws -> BoilerLog? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(BoilerLog.self, from: Data(contentsOf: file))
    }

    public func save(_ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}
