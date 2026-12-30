import Foundation

public struct OilBar: Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let litres: Double
    public var day: LocalDay { LocalDay(seconds: start) }
}

/// July to June, so that a winter isn't cut in half.
public struct HeatingYear: Equatable, Sendable, Identifiable {
    public let first: LocalDay
    public let litres: Double
    /// Both ends of the year lie between readings.
    public let isComplete: Bool
    public var id: Int { first.year }
    /// "25/26"
    public var name: String { String(format: "%02d/%02d", first.year % 100, (first.year + 1) % 100) }

    static func first(of day: LocalDay) -> LocalDay { LocalDay(year: day.month >= 7 ? day.year : day.year - 1, month: 7, day: 1) }
}

/// Consumption between the readings. Nobody knows how it was spread there, so it is taken as even.
public struct OilHistory: Equatable, Sendable {
    private struct Point: Equatable, Sendable {
        let time: Double
        let meter: Double
    }

    private let points: [Point]
    public let days: [OilBar]
    public let weeks: [OilBar]
    public let months: [OilBar]
    public let years: [HeatingYear]
    /// What should be left in the tank as of the last reading. Nil until the tank's content was entered once.
    public let level: Double?

    public init(_ entries: [OilEntry] = []) {
        var points: [Point] = []
        for entry in entries where entry.kind == .reading {
            let time = entry.day.start
            // The last one of a day counts. A meter that went backwards is a typing error, which the app points out.
            if points.last?.time == time { points.removeLast() }
            points.append(Point(time: time, meter: max(entry.litres, points.last?.meter ?? 0)))
        }
        self.points = points
        days = Self.bars(points, .day)
        weeks = Self.bars(points, .weekOfYear)
        months = Self.bars(points, .month)
        years = Self.years(points)
        level = Self.level(entries, points)
    }

    public var first: LocalDay? { points.first.map { LocalDay(seconds: $0.time) } }
    public var last: LocalDay? { points.last.map { LocalDay(seconds: $0.time) } }

    /// Litres between two moments, as far as there are readings.
    public func used(from start: Double, to end: Double) -> Double? { Self.used(points, start, end) }

    /// The heating year of the last reading so far, and the one before up to the same day.
    public var thisYear: (now: HeatingYear, before: Double?)? {
        guard let last, let now = years.last else { return nil }
        let start = now.first.adding(-1, .year).start, end = last.adding(-1, .year).start
        guard let first = points.first, first.time <= start else { return (now, nil) }
        return (now, used(from: start, to: end))
    }

    public func bars(_ detail: Detail, in viewport: Viewport) -> [OilBar] {
        let all = switch detail {
        case .tenMinutes, .hours, .days: days
        case .weeks: weeks
        case .months: months
        }
        return all.filter { $0.end > viewport.start && $0.start < viewport.end }
    }

    private static func meter(_ points: [Point], _ time: Double) -> Double {
        var low = 0, high = points.count - 1
        if time <= points[low].time { return points[low].meter }
        if time >= points[high].time { return points[high].meter }
        while high - low > 1 {
            let middle = (low + high) / 2
            if points[middle].time <= time { low = middle } else { high = middle }
        }
        let a = points[low], b = points[high]
        return a.meter + (b.meter - a.meter) * (time - a.time) / (b.time - a.time)
    }

    private static func used(_ points: [Point], _ start: Double, _ end: Double) -> Double? {
        guard points.count > 1, let first = points.first, let last = points.last, end > first.time, start < last.time else { return nil }
        return meter(points, end) - meter(points, start)
    }

    private static func bars(_ points: [Point], _ unit: Calendar.Component) -> [OilBar] {
        guard let first = points.first, let last = points.last else { return [] }
        var bars: [OilBar] = []
        var start = LocalDay.calendar.dateInterval(of: unit, for: Date(timeIntervalSince1970: first.time))!.start
        while start.timeIntervalSince1970 < last.time {
            let end = LocalDay.calendar.date(byAdding: unit, value: 1, to: start)!
            let from = start.timeIntervalSince1970, to = end.timeIntervalSince1970
            bars.append(OilBar(start: from, end: to, litres: meter(points, to) - meter(points, from)))
            start = end
        }
        return bars
    }

    private static func years(_ points: [Point]) -> [HeatingYear] {
        guard let first = points.first, let last = points.last else { return [] }
        var years: [HeatingYear] = []
        var start = HeatingYear.first(of: LocalDay(seconds: first.time))
        while start.start < last.time {
            let end = start.adding(1, .year)
            let isComplete = first.time <= start.start && last.time >= end.start
            years.append(HeatingYear(first: start, litres: meter(points, end.start) - meter(points, start.start), isComplete: isComplete))
            start = end
        }
        return years
    }

    private static func level(_ entries: [OilEntry], _ points: [Point]) -> Double? {
        guard let known = entries.last(where: { $0.kind == .level }), let last = points.last else { return nil }
        let delivered = entries.filter { $0.kind == .delivery && $0.day > known.day }.map(\.litres).reduce(0, +)
        return max(0, known.litres + delivered - (last.meter - meter(points, known.day.start)))
    }
}
