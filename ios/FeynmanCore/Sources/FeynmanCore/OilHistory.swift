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

/// Consumption between the readings. It follows the burner's hours where the water's history shows them, and is taken as even elsewhere.
public struct OilHistory: Equatable, Sendable {
    private struct Point: Equatable, Sendable {
        let time: Double
        let meter: Double
    }

    private struct Meter: Equatable, Sendable {
        let points: [Point]
        let water: RodHistory

        func at(_ time: Double) -> Double {
            var low = 0, high = points.count - 1
            if time <= points[low].time { return points[low].meter }
            if time >= points[high].time { return points[high].meter }
            while high - low > 1 {
                let middle = (low + high) / 2
                if points[middle].time <= time { low = middle } else { high = middle }
            }
            let a = points[low], b = points[high]
            let share = water.burnerShare(from: a.time, to: b.time, until: time, litres: b.meter - a.meter) ?? (time - a.time) / (b.time - a.time)
            return a.meter + (b.meter - a.meter) * share
        }
    }

    private let meter: Meter
    public let days: [OilBar]
    public let weeks: [OilBar]
    public let months: [OilBar]
    public let years: [HeatingYear]
    /// What should be left in the tank as of the last reading. Nil until the tank's content was entered once.
    public let level: Double?

    public init(_ entries: [OilEntry] = [], water: RodHistory = RodHistory()) {
        var points: [Point] = []
        for entry in entries where entry.kind == .reading {
            let time = entry.day.start
            // The last one of a day counts. A meter that went backwards is a typing error, which the app points out.
            if points.last?.time == time { points.removeLast() }
            points.append(Point(time: time, meter: max(entry.litres, points.last?.meter ?? 0)))
        }
        let meter = Meter(points: points, water: water)
        self.meter = meter
        days = Self.bars(meter, .day)
        weeks = Self.bars(meter, .weekOfYear)
        months = Self.bars(meter, .month)
        years = Self.years(meter)
        level = Self.level(entries, meter)
    }

    public var first: LocalDay? { meter.points.first.map { LocalDay(seconds: $0.time) } }
    public var last: LocalDay? { meter.points.last.map { LocalDay(seconds: $0.time) } }

    /// Litres between two moments, as far as there are readings.
    public func used(from start: Double, to end: Double) -> Double? { Self.used(meter, start, end) }

    /// The heating year of the last reading so far, and the one before up to the same day.
    public var thisYear: (now: HeatingYear, before: Double?)? {
        guard let last, let now = years.last else { return nil }
        let start = now.first.adding(-1, .year).start, end = last.adding(-1, .year).start
        guard let first = meter.points.first, first.time <= start else { return (now, nil) }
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

    private static func used(_ meter: Meter, _ start: Double, _ end: Double) -> Double? {
        guard meter.points.count > 1, let first = meter.points.first, let last = meter.points.last, end > first.time, start < last.time else { return nil }
        return meter.at(end) - meter.at(start)
    }

    private static func bars(_ meter: Meter, _ unit: Calendar.Component) -> [OilBar] {
        guard let first = meter.points.first, let last = meter.points.last else { return [] }
        var bars: [OilBar] = []
        var start = LocalDay.calendar.dateInterval(of: unit, for: Date(timeIntervalSince1970: first.time))!.start
        while start.timeIntervalSince1970 < last.time {
            let end = LocalDay.calendar.date(byAdding: unit, value: 1, to: start)!
            let from = start.timeIntervalSince1970, to = end.timeIntervalSince1970
            bars.append(OilBar(start: from, end: to, litres: meter.at(to) - meter.at(from)))
            start = end
        }
        return bars
    }

    private static func years(_ meter: Meter) -> [HeatingYear] {
        guard let first = meter.points.first, let last = meter.points.last else { return [] }
        var years: [HeatingYear] = []
        var start = HeatingYear.first(of: LocalDay(seconds: first.time))
        while start.start < last.time {
            let end = start.adding(1, .year)
            let isComplete = first.time <= start.start && last.time >= end.start
            years.append(HeatingYear(first: start, litres: meter.at(end.start) - meter.at(start.start), isComplete: isComplete))
            start = end
        }
        return years
    }

    private static func level(_ entries: [OilEntry], _ meter: Meter) -> Double? {
        guard let known = entries.last(where: { $0.kind == .level }), let last = meter.points.last else { return nil }
        let delivered = entries.filter { $0.kind == .delivery && $0.day > known.day }.map(\.litres).reduce(0, +)
        return max(0, known.litres + delivered - (last.meter - meter.at(known.day.start)))
    }
}
