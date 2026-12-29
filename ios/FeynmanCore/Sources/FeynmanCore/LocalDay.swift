import Foundation

/// A calendar day at the house, such as 2026-05-16. The inverter logs in Berlin time wherever the phone is.
public struct LocalDay: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(_ date: Date) {
        let parts = Self.calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year!, month: parts.month!, day: parts.day!)
    }

    public init(seconds: Double) { self.init(Date(timeIntervalSince1970: seconds)) }

    public init?(_ text: String) {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard text.count == 10, parts.count == 3 else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let day = LocalDay(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a day")
        }
        self = day
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// Noon, so that adding days never lands on a clock change.
    public var date: Date { Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }

    /// Midnight, in seconds since 1970.
    public var start: Double { Self.calendar.startOfDay(for: date).timeIntervalSince1970 }

    public func adding(_ value: Int, _ component: Calendar.Component = .day) -> LocalDay {
        LocalDay(Self.calendar.date(byAdding: component, value: value, to: date)!)
    }

    public func days(until other: LocalDay) -> Int {
        Self.calendar.dateComponents([.day], from: date, to: other.date).day!
    }

    public static func < (a: LocalDay, b: LocalDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
}
