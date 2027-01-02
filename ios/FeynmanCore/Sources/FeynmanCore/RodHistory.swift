import Foundation

/// Every quarter hour of the rod's history, without gaps in the numbering.
public struct RodSeries: Codable, Equatable, Sendable {
    static let length = 900.0

    private(set) var first = 0
    private(set) var wattHours: [Float?] = []
    private(set) var waterC: [Float?] = []

    public init() {}

    mutating func merge(_ samples: [Int: RodSample]) {
        guard let low = samples.keys.min(), let high = samples.keys.max() else { return }
        if wattHours.isEmpty { first = low }
        let before = max(0, first - low), after = max(0, high - (first + wattHours.count) + 1)
        if before + after > 0 {
            func extended(_ values: [Float?]) -> [Float?] { Array(repeating: nil, count: before) + values + Array(repeating: nil, count: after) }
            wattHours = extended(wattHours)
            waterC = extended(waterC)
            first -= before
        }
        for (index, sample) in samples {
            wattHours[index - first] = sample.wattHours.map { Float($0) }
            waterC[index - first] = sample.waterC.map { Float($0) }
        }
    }

    var end: Int { first + wattHours.count }
    /// Seconds since 1970. Nil without any values.
    public var start: Double? { wattHours.isEmpty ? nil : Double(first) * Self.length }

    subscript(slot: Int) -> RodSample? {
        guard (first..<end).contains(slot) else { return nil }
        // Float leaves 52.3 slightly above or below.
        func value(_ number: Float?) -> Double? { number.map { (Double($0) * 10).rounded() / 10 } }
        let sample = RodSample(wattHours: value(wattHours[slot - first]), waterC: value(waterC[slot - first]))
        return sample == RodSample() ? nil : sample
    }

    var samples: [Int: RodSample] {
        Dictionary(uniqueKeysWithValues: (first..<end).compactMap { slot in self[slot].map { (slot, $0) } })
    }

    public var lastDay: LocalDay? { wattHours.isEmpty ? nil : LocalDay(seconds: Double(end - 1) * Self.length) }
}

public struct RodBar: Equatable, Sendable {
    public let start: Double
    public let end: Double
    /// What was measured. Nil where there are no values.
    public let wattHours: Double?
    /// What the rod probably used besides, while nobody measured it.
    public let estimatedWattHours: Double
    /// The mean temperature of the water.
    public let waterC: Double?
    /// From the coldest to the warmest reading. Only for whole days, weeks and months.
    public var waterRange: ClosedRange<Double>?
    /// How long each source heated the water.
    public let hours: [HeatSource: Double]
    public var day: LocalDay { LocalDay(seconds: start) }
    public var middle: Double { (start + end) / 2 }
    public var allWattHours: Double? { wattHours == nil && estimatedWattHours <= 0 ? nil : (wattHours ?? 0) + estimatedWattHours }

    /// Four of five estimates for hidden days and months were within this range.
    public var estimatedRange: ClosedRange<Double> {
        let days = (end - start) / 86_400, kWh = estimatedWattHours / 1000
        let error = days < 1.5 ? (kWh < 1 ? 0.3 : kWh < 5 ? 1.2 : kWh < 10 ? 1.8 : 2.5) : max(0.2 * kWh, min(5, 1.8 * days.squareRoot()))
        return max(0, kWh - error) * 1000...(kWh + error) * 1000
    }
}

/// The rod's energy, the water's temperature and what heated it, in the levels of detail that the timeline draws.
public struct RodHistory: Equatable, Sendable {
    private struct Sum: Equatable, Sendable {
        var wattHours = 0.0, estimatedWh = 0.0, degrees = 0.0
        /// The burner's hours that no reading shows.
        var guessedHours = 0.0
        /// Quarter hours with sun, and those of them without a reading of the water.
        var sunny: Int32 = 0, unseen: Int32 = 0
        var burner = BurnerTime()
        var measured: Int32 = 0, readings: Int32 = 0, known: Int32 = 0
        var heated = SIMD8<Int32>()
    }

    /// How long the burner heated, and what made its hours need more or less oil.
    struct BurnerTime: Equatable, Sendable {
        var hours = 0.0
        /// The same hours, each weighted by how cold it was.
        var cold = 0.0
        /// Those in which the water got clearly warmer.
        var heatingUp = 0.0

        static func - (a: BurnerTime, b: BurnerTime) -> BurnerTime { BurnerTime(hours: a.hours - b.hours, cold: a.cold - b.cold, heatingUp: a.heatingUp - b.heatingUp) }
    }

    /// The water at one moment.
    public struct Water: Equatable, Sendable {
        public let time: Double
        public let degrees: Double
        public let source: HeatSource?
    }

    private let series: RodSeries
    private let sources: [HeatSource?]
    /// Days with hardly any reading, numbered like the series.
    private let emptyDays: [Range<Int>]
    /// Running totals, so that any stretch is a single subtraction.
    private let totals: [Sum]
    public let days: [RodBar]
    public let weeks: [RodBar]
    public let months: [RodBar]

    public init(_ series: RodSeries = RodSeries(), _ conditions: HeatConditions = HeatConditions()) {
        let labels = HeatLabels(series, conditions), sources = labels.sources
        var totals = [Sum()]
        totals.reserveCapacity(series.wattHours.count + 1)
        for index in series.wattHours.indices {
            var next = totals[index]
            if let energy = series.wattHours[index] { next.wattHours += Double(energy); next.measured += 1 }
            if let energy = labels.rodWh[index] { next.estimatedWh += Double(energy) }
            if let water = series.waterC[index] { next.degrees += Double(water); next.readings += 1 }
            if labels.sunny[index] { next.sunny += 1; next.unseen += series.waterC[index] == nil ? 1 : 0 }
            if let source = sources[index], source != .burner { next.heated[source.rawValue] += 1 }
            if let burner = labels.burner[index] {
                let hours = Double(burner) / 4
                next.known += 1
                next.burner.hours += hours
                if sources[index] != .burner { next.guessedHours += hours }
                next.burner.cold += hours * Double(labels.cold[index])
                next.burner.heatingUp += Double(labels.heatingUp[index]) / 4
            }
            totals.append(next)
        }
        self.series = series
        self.sources = sources
        emptyDays = labels.emptyDays
        self.totals = totals
        func bars(_ unit: Calendar.Component) -> [RodBar] {
            guard totals.count > 1 else { return [] }
            var bars: [RodBar] = []
            var start = LocalDay.calendar.dateInterval(of: unit, for: Date(timeIntervalSince1970: Double(series.first) * RodSeries.length))!.start
            while start.timeIntervalSince1970 < Double(series.end) * RodSeries.length {
                let end = LocalDay.calendar.date(byAdding: unit, value: 1, to: start)!
                var bar = Self.bar(totals, series.first, start.timeIntervalSince1970, end.timeIntervalSince1970)
                let low = max(0, Int(bar.start / RodSeries.length) - series.first), high = min(series.waterC.count, Int(bar.end / RodSeries.length) - series.first)
                let water = series.waterC[low..<max(low, high)].compactMap { $0 }
                if let coldest = water.min(), let warmest = water.max() { bar.waterRange = Double(coldest)...Double(warmest) }
                bars.append(bar)
                start = end
            }
            return bars
        }
        days = bars(.day)
        weeks = bars(.weekOfYear)
        months = bars(.month)
    }

    /// Apart from what heated the water.
    public func hasSameValues(as other: RodHistory) -> Bool { series == other.series }

    /// The end of the last quarter hour with values.
    var end: Double? { totals.count > 1 ? Double(series.end) * RodSeries.length : nil }

    public var first: LocalDay? { totals.count > 1 ? LocalDay(seconds: Double(series.first) * RodSeries.length) : nil }

    /// Rounded to whole quarter hours.
    public func sum(from start: Double, to end: Double) -> RodBar { Self.bar(totals, series.first, start, end) }

    /// Nil where nothing was measured. Quicker than `sum`, because it is asked for every hour of years.
    func wattHours(from start: Double, to end: Double) -> Double? {
        let a = total(start), b = total(max(start, end))
        return b.measured > a.measured ? b.wattHours - a.wattHours : nil
    }

    /// The rod's energy on a day of which at most a sixth is missing. Single gaps between readings don't count as missing.
    func wholeDay(from start: Double, to end: Double) -> Double? {
        let low = Int((start / RodSeries.length).rounded()) - series.first, high = Int((end / RodSeries.length).rounded()) - series.first
        let water = series.waterC
        func isKnown(_ index: Int) -> Bool { water.indices.contains(index) && water[index] != nil }
        let known = (low..<high).filter { isKnown($0) || isKnown($0 - 1) && isKnown($0 + 1) }.count
        return known >= 80 ? wattHours(from: start, to: end) ?? 0 : nil
    }

    private func total(_ time: Double) -> Sum {
        totals[min(totals.count - 1, max(0, Int((time / RodSeries.length).rounded()) - series.first))]
    }

    /// How much of the burner's time between two moments was over at a third. Nil where too little is known, or far too little of the burner for that much oil.
    func burnerShare(from start: Double, to end: Double, until time: Double, litres: Double) -> Double? {
        // The meter can be read a little later than the water.
        let known = self.end ?? end, end = end - known < 6 * 3600 ? min(end, max(start, known)) : end
        let hours = burner(from: start, to: end).hours
        // It burns about a litre an hour.
        guard coverage(from: start, to: end) >= 0.95, hours > 0, litres <= 2 * hours else { return nil }
        return min(1, burner(from: start, to: time).hours / hours)
    }

    func burner(from start: Double, to end: Double) -> BurnerTime { total(max(start, end)).burner - total(start).burner }

    /// How much of the burner's time in a stretch doesn't show in the water's temperature, because readings are missing.
    func guessedShare(from start: Double, to end: Double) -> Double {
        let a = total(start), b = total(max(start, end)), hours = b.burner.hours - a.burner.hours
        return hours > 0.001 ? min(1, max(0, (b.guessedHours - a.guessedHours) / hours)) : 0
    }

    /// How much of a stretch's daylight has no readings of the water. Before the first and after the last one that is all of it.
    func unseenSunShare(from start: Double, to end: Double) -> Double {
        let a = total(start), b = total(max(start, end)), sunny = b.sunny - a.sunny
        guard sunny > 0 else { return b.readings > a.readings ? 0 : 1 }
        return Double(b.unseen - a.unseen) / Double(sunny)
    }

    /// The share of a stretch with readings of the water.
    func readShare(from start: Double, to end: Double) -> Double { share(from: start, to: end) { $0.readings } }

    /// The longest run of days in a stretch with hardly any reading.
    func longestGap(from start: Double, to end: Double) -> Int {
        let low = Int((start / RodSeries.length).rounded()) - series.first, high = Int((end / RodSeries.length).rounded()) - series.first
        var longest = 0, run = 0, last = Int.min
        for day in emptyDays where day.upperBound > low && day.lowerBound < high {
            run = day.lowerBound == last ? run + 1 : 1
            last = day.upperBound
            longest = max(longest, run)
        }
        return longest
    }

    /// The share of a stretch for which the energy is known.
    func measuredShare(from start: Double, to end: Double) -> Double {
        guard end > start else { return 0 }
        return min(1, Double(total(end).measured - total(start).measured) * RodSeries.length / (end - start))
    }

    /// The share of a stretch for which the burner's time is known or estimated.
    func coverage(from start: Double, to end: Double) -> Double { share(from: start, to: end) { $0.known } }

    private func share(from start: Double, to end: Double, _ count: (Sum) -> Int32) -> Double {
        let low = Int((start / RodSeries.length).rounded()), high = Int((end / RodSeries.length).rounded())
        guard high > low, low >= series.first, high <= series.end else { return 0 }
        return Double(count(totals[high - series.first]) - count(totals[low - series.first])) / Double(high - low)
    }

    public func bars(_ detail: Detail, in viewport: Viewport) -> [RodBar] {
        let all: [RodBar]
        switch detail {
        case .tenMinutes, .hours:
            guard totals.count > 1 else { return [] }
            let low = max(Int((Double(series.first) * RodSeries.length / 3600).rounded(.down)), Int((viewport.start / 3600).rounded(.down)) - 1)
            let high = min(Int((Double(series.end) * RodSeries.length / 3600).rounded(.up)), Int((viewport.end / 3600).rounded(.up)) + 1)
            return low < high ? (low..<high).map { Self.bar(totals, series.first, Double($0) * 3600, Double($0 + 1) * 3600) } : []
        case .days: all = days
        case .weeks: all = weeks
        case .months: all = months
        }
        // One more on each side, so that a bar at the edge isn't missing.
        let margin = all.first.map { $0.end - $0.start } ?? 0
        return all.filter { $0.end > viewport.start - margin && $0.start < viewport.end + margin }
    }

    /// Every reading in the viewport and one beyond each side, so that the line reaches the edges.
    public func water(in viewport: Viewport) -> [Water?] {
        let low = max(series.first, Int((viewport.start / RodSeries.length).rounded(.down)) - 1)
        let high = min(series.end, Int((viewport.end / RodSeries.length).rounded(.up)) + 1)
        return low < high ? (low..<high).map(water(at:)) : []
    }

    public func water(at time: Double) -> Water? {
        let index = Int((time / RodSeries.length).rounded(.down))
        return (series.first..<series.end).contains(index) ? water(at: index) : nil
    }

    private func water(at index: Int) -> Water? {
        series.waterC[index - series.first].map { Water(time: (Double(index) + 0.5) * RodSeries.length, degrees: Double($0), source: sources[index - series.first]) }
    }

    private static func bar(_ totals: [Sum], _ first: Int, _ start: Double, _ end: Double) -> RodBar {
        func total(_ time: Double) -> Sum { totals[min(totals.count - 1, max(0, Int((time / RodSeries.length).rounded()) - first))] }
        let a = total(start), b = total(max(start, end)), heated = b.heated &- a.heated, burner = (b.burner - a.burner).hours
        return RodBar(
            start: start, end: end, wattHours: b.measured > a.measured ? b.wattHours - a.wattHours : nil, estimatedWattHours: b.estimatedWh - a.estimatedWh,
            waterC: b.readings > a.readings ? (b.degrees - a.degrees) / Double(b.readings - a.readings) : nil,
            hours: Dictionary(uniqueKeysWithValues: HeatSource.allCases.compactMap { source in
                if source == .burner { return burner > 0.001 ? (source, burner) : nil }
                return heated[source.rawValue] > 0 ? (source, Double(heated[source.rawValue]) * RodSeries.length / 3600) : nil
            })
        )
    }
}

/// The rod's history: my-PV's own values, which come with the app, and after them what the app and its widget read at home.
public actor RodStore {
    /// Only my-PV's values. They are complete, unlike the app's.
    public nonisolated let measured: RodSeries
    private let file: URL
    private var own: RodSeries

    public init(directory: URL, measured: @autoclosure () -> [Int: RodSample] = [:]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appending(path: "own.json")
        // Earlier versions copied the app's values there.
        for old in ["rod.json", "quarters.json", "quarter-hours.json"] { try? FileManager.default.removeItem(at: directory.appending(path: old)) }
        var series = RodSeries()
        series.merge(measured())
        self.measured = series
        own = (try? JSONDecoder().decode(RodSeries.self, from: Data(contentsOf: file))) ?? RodSeries()
    }

    public var series: RodSeries {
        var all = measured
        all.merge(own.samples.filter { measured[$0.key] == nil })
        return all
    }

    public func add(_ readings: [RodReading]) throws {
        var new = own
        new.merge(RodReading.quarters(readings))
        guard new != own else { return }
        own = new
        try JSONEncoder().encode(own).write(to: file, options: .atomic)
    }
}
