import Foundation

public struct OilBar: Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let litres: Double
    /// At least partly after the last reading.
    public var isEstimated = false
    public var day: LocalDay { LocalDay(seconds: start) }
}

/// What was probably used since the last reading.
public struct OilEstimate: Equatable, Sendable {
    public let litres: Double
    public let until: Date
    /// The share of that time for which the water's temperature is known. The oil of the rest is missing.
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
        /// Litres for each hour of the burner.
        let rate: Double
        /// When the estimate starts and ends. Nil without one.
        let open: ClosedRange<Double>?

        init(points: [Point], water: RodHistory) {
            self.points = points
            self.water = water
            rate = Self.rate(points, water)
            // Nobody knows at what time of the day the meter was read.
            let start = (points.last?.time ?? .infinity) + 12 * 3600
            open = water.end.flatMap { $0 > start && water.coverage(from: start, to: $0) >= Meter.leastKnown ? start...$0 : nil }
        }

        private static let leastKnown = 0.5
        /// The rate changes with the use of the house, so each pair of readings moves it, more so after a long time and for much oil
        /// (a Kalman filter for a random walk). Predicting each of 63 stretches from those before it, this was off by 11 %, a plain
        /// average by 14 %. Models with more inputs gained at most one more.
        private static func rate(_ points: [Point], _ water: RodHistory) -> Double {
            // It begins with a litre an hour, give or take a third.
            var rate = 1.0, doubt = 0.1, last: Double?
            for (a, b) in zip(points, points.dropFirst()) {
                doubt += 0.01 * (a.time - (last ?? a.time)) / (30 * 86_400)
                last = a.time
                let used = b.meter - a.meter
                guard let hours = water.burnerHours(from: a.time, to: b.time), used <= 2 * hours else { continue }
                // Nobody knows the time of day of a reading, which is worth about five litres.
                let error = pow(0.12 * max(used, 10), 2) + 25
                let gain = doubt * hours / (hours * hours * doubt + error)
                rate += gain * (used - rate * hours)
                doubt *= 1 - gain * hours
            }
            return rate
        }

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
            let share = water.burnerShare(from: a.time, to: b.time, until: time, litres: b.meter - a.meter) ?? (time - a.time) / (b.time - a.time)
            return a.meter + (b.meter - a.meter) * share
        }

        func estimated(until time: Double) -> Double {
            guard let open, time > open.lowerBound else { return 0 }
            return rate * (water.sum(from: open.lowerBound, to: min(time, open.upperBound)).hours[.burner] ?? 0)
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
        estimate = meter.open.map {
            OilEstimate(litres: meter.estimated(until: $0.upperBound), until: Date(timeIntervalSince1970: $0.upperBound), knownShare: water.coverage(from: $0.lowerBound, to: $0.upperBound))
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
        OilBar(start: start, end: end, litres: meter.at(end) - meter.at(start), isEstimated: meter.open.map { end > $0.lowerBound } ?? false)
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
            let isComplete = first.time <= start.start && last.time >= end.start
            years.append(HeatingYear(first: start, litres: meter.at(end.start) - meter.at(start.start), isComplete: isComplete))
            start = end
        }
        return years
    }

    private static func level(_ entries: [OilEntry], _ meter: Meter) -> Double? {
        guard let known = entries.last(where: { $0.kind == .level }), let last = meter.end else { return nil }
        let delivered = entries.filter { $0.kind == .delivery && $0.day > known.day }.map(\.litres).reduce(0, +)
        return max(0, known.litres + delivered - (meter.at(last) - meter.at(known.day.start)))
    }
}
