import Foundation

public struct OilBar: Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let litres: Double
    /// The part about which neither the meter nor the water's temperature tells when it was burnt.
    public var estimatedLitres = 0.0
    /// What came after the last reading. The next one corrects it.
    public var openLitres = 0.0
    /// Both of them, without counting anything twice.
    public var unsureLitres = 0.0
    /// A reading in the middle of a month hardly matters to a year.
    public var isEstimated: Bool { unsureLitres > 0.1 * litres }
    /// Estimates for days and weeks can be off by about a third.
    public var estimatedRange: ClosedRange<Double> { litres - unsureLitres / 3...litres + unsureLitres / 3 }
    public var day: LocalDay { LocalDay(seconds: start) }
}

/// What was probably used since the last reading.
public struct OilEstimate: Equatable, Sendable {
    public let litres: Double
    /// Four of five estimates were within this range.
    public let range: ClosedRange<Double>
    public let until: Date
    /// The share of that time about which enough is known. The oil of the rest is missing.
    public let knownShare: Double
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
/// After the last reading it is estimated from those hours, at the rate that the readings before it show. Every new reading corrects it.
public struct OilHistory: Equatable, Sendable {
    private struct Point: Equatable, Sendable {
        let time: Double
        let meter: Double
    }

    private struct Meter: Equatable, Sendable {
        let points: [Point]
        let water: RodHistory
        /// When the estimate starts and ends. Nil without one.
        let open: ClosedRange<Double>?
        /// For all of that time.
        let openLitres: Double

        init(points: [Point], water: RodHistory) {
            self.points = points
            self.water = water
            let start = points.last?.time ?? .infinity
            open = water.end.flatMap { $0 > start && water.coverage(from: start, to: $0) >= Meter.leastKnown ? start...$0 : nil }
            openLitres = open.map { BurnerRate(points.map { ($0.time, $0.meter) }, water).litres(water.burner(from: $0.lowerBound, to: $0.upperBound)) } ?? 0
        }

        private static let leastKnown = 0.5

        /// As far as anything is known.
        var end: Double? { open?.upperBound ?? points.last?.time }

        func at(_ time: Double) -> Double {
            var low = 0, high = points.count - 1
            if time <= points[low].time { return points[low].meter }
            if time >= points[high].time { return points[high].meter + estimated(until: time) }
            while high - low > 1 {
                let middle = (low + high) / 2
                if points[middle].time <= time { low = middle } else { high = middle }
            }
            let a = points[low], b = points[high]
            return a.meter + (b.meter - a.meter) * (burnerShare(a, b, until: time) ?? (time - a.time) / (b.time - a.time))
        }

        private func burnerShare(_ a: Point, _ b: Point, until time: Double) -> Double? {
            water.burnerShare(from: a.time, to: b.time, until: time, litres: b.meter - a.meter)
        }

        /// Between two readings the meter knows the sum. When a part of it was burnt shows only where there are readings of the water.
        func guessed(_ start: Double, _ end: Double) -> Double {
            guard let first = points.first, let last = points.last, points.count > 1, start < last.time, end > first.time else { return 0 }
            let low = max(0, (points.firstIndex { $0.time > start } ?? 1) - 1), high = min(points.count - 2, (points.lastIndex { $0.time < end } ?? 0))
            // All stretches in between are complete.
            return Set([low, high]).reduce(0) { sum, index in
                let a = points[index], b = points[index + 1], from = max(start, a.time), to = min(end, b.time)
                guard from < to, from > a.time || to < b.time else { return sum }
                return sum + (at(to) - at(from)) * (burnerShare(a, b, until: to) == nil ? 1 : water.guessedShare(from: from, to: to))
            }
        }

        func estimated(until time: Double) -> Double {
            guard let open, time > open.lowerBound else { return 0 }
            let hours = water.burner(from: open.lowerBound, to: open.upperBound).hours
            return hours > 0 ? openLitres * water.burner(from: open.lowerBound, to: min(time, open.upperBound)).hours / hours : 0
        }
    }

    private let meter: Meter
    public let days: [OilBar]
    public let weeks: [OilBar]
    public let months: [OilBar]
    public let years: [HeatingYear]
    /// What should be left in the tank by now, with the estimate since the last reading. Nil until the tank's content was entered once.
    public let level: Double?
    public let estimate: OilEstimate?

    public init(_ entries: [OilEntry] = [], water: RodHistory = RodHistory()) {
        var points: [Point] = []
        for entry in entries where entry.kind == .reading {
            // The last one of a day counts. A meter that went backwards is a typing error, which the app points out.
            if let last = points.last, LocalDay(seconds: last.time) == entry.day { points.removeLast() }
            points.append(Point(time: entry.moment, meter: max(entry.litres, points.last?.meter ?? 0)))
        }
        let meter = Meter(points: points, water: water)
        self.meter = meter
        days = Self.bars(meter, .day)
        weeks = Self.bars(meter, .weekOfYear)
        months = Self.bars(meter, .month)
        years = Self.years(meter)
        level = Self.level(entries, meter)
        estimate = meter.open.map {
            let litres = meter.openLitres, error = Self.error(water, $0) * max(20, litres)
            return OilEstimate(
                litres: litres, range: max(0, litres - error)...(litres + error), until: Date(timeIntervalSince1970: $0.upperBound),
                knownShare: water.coverage(from: $0.lowerBound, to: $0.upperBound)
            )
        }
    }

    /// Four of five estimates were not further off than this, depending on which readings of the water were missing.
    private static func error(_ water: RodHistory, _ time: ClosedRange<Double>) -> Double {
        switch water.longestGap(from: time.lowerBound, to: time.upperBound) {
        case 0: water.readShare(from: time.lowerBound, to: time.upperBound) >= 0.95 ? 0.16 : 0.23
        case ..<14: 0.28
        default: 0.4
        }
    }

    public var first: LocalDay? { meter.points.first.map { LocalDay(seconds: $0.time) } }
    public var last: LocalDay? { meter.points.last.map { LocalDay(seconds: $0.time) } }

    /// Litres between two moments, as far as there are readings.
    public func used(from start: Double, to end: Double) -> Double? { Self.used(meter, start, end) }

    /// The current heating year so far, and the one before up to the same day.
    public var thisYear: (now: HeatingYear, before: Double?)? {
        guard let last = meter.end, let now = years.last else { return nil }
        let start = now.first.adding(-1, .year).start, end = LocalDay(seconds: last).adding(-1, .year).start
        guard let first = meter.points.first, first.time <= start else { return (now, nil) }
        return (now, used(from: start, to: end))
    }

    public func bars(_ detail: Detail, in viewport: Viewport) -> [OilBar] {
        let all: [OilBar] = switch detail {
        case .tenMinutes, .hours: hours(in: viewport)
        case .days: days
        case .weeks: weeks
        case .months: months
        }
        return all.filter { $0.end > viewport.start && $0.start < viewport.end }
    }

    private func hours(in viewport: Viewport) -> [OilBar] {
        guard let first = meter.points.first, let last = meter.end else { return [] }
        let low = Int((max(viewport.start, first.time) / 3600).rounded(.down)), high = Int((min(viewport.end, last) / 3600).rounded(.up))
        return low < high ? (low..<high).map { Self.bar(meter, Double($0) * 3600, Double($0 + 1) * 3600) } : []
    }

    private static func bar(_ meter: Meter, _ start: Double, _ end: Double) -> OilBar {
        let open = meter.estimated(until: end) - meter.estimated(until: start), guessed = meter.guessed(start, end)
        let openGuessed = meter.open.map { open * meter.water.guessedShare(from: max(start, $0.lowerBound), to: min(end, $0.upperBound)) } ?? 0
        return OilBar(start: start, end: end, litres: meter.at(end) - meter.at(start), estimatedLitres: guessed + openGuessed, openLitres: open, unsureLitres: guessed + open)
    }

    /// For any stretch. Nil where nothing is known.
    public func bar(from start: Double, to end: Double) -> OilBar? { used(from: start, to: end).map { _ in Self.bar(meter, start, end) } }

    /// The two readings around a stretch and what was used between them. Nil after the last reading.
    public func readings(around start: Double, _ end: Double) -> (first: LocalDay, last: LocalDay, litres: Double)? {
        guard let a = meter.points.last(where: { $0.time <= start }) ?? meter.points.first, let b = meter.points.first(where: { $0.time >= end }), a.time < b.time else { return nil }
        return (LocalDay(seconds: a.time), LocalDay(seconds: b.time), b.meter - a.meter)
    }

    private static func used(_ meter: Meter, _ start: Double, _ end: Double) -> Double? {
        guard meter.points.count > 1, let first = meter.points.first, let last = meter.end, end > first.time, start < last else { return nil }
        return meter.at(end) - meter.at(start)
    }

    private static func bars(_ meter: Meter, _ unit: Calendar.Component) -> [OilBar] {
        guard let first = meter.points.first, let last = meter.end else { return [] }
        var bars: [OilBar] = []
        var start = LocalDay.calendar.dateInterval(of: unit, for: Date(timeIntervalSince1970: first.time))!.start
        while start.timeIntervalSince1970 < last {
            let end = LocalDay.calendar.date(byAdding: unit, value: 1, to: start)!
            bars.append(bar(meter, start.timeIntervalSince1970, end.timeIntervalSince1970))
            start = end
        }
        return bars
    }

    private static func years(_ meter: Meter) -> [HeatingYear] {
        guard let first = meter.points.first, let last = meter.points.last else { return [] }
        var years: [HeatingYear] = []
        var start = HeatingYear.first(of: LocalDay(seconds: first.time))
        while start.start < meter.end ?? last.time {
            let end = start.adding(1, .year)
            let isComplete = LocalDay(seconds: first.time) <= start && last.time >= end.start
            years.append(HeatingYear(first: start, litres: meter.at(end.start) - meter.at(start.start), isComplete: isComplete))
            start = end
        }
        return years
    }

    private static func level(_ entries: [OilEntry], _ meter: Meter) -> Double? {
        guard let known = entries.last(where: { $0.kind == .level }), let last = meter.end else { return nil }
        let delivered = entries.filter { $0.kind == .delivery && $0.day > known.day }.map(\.litres).reduce(0, +)
        return max(0, known.litres + delivered - (meter.at(last) - meter.at(known.moment)))
    }
}
