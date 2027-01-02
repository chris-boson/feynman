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
    /// Nil where there are no values.
    public let wattHours: Double?
    /// The mean temperature of the water.
    public let waterC: Double?
    /// From the coldest to the warmest reading. Only for whole days, weeks and months.
    public var waterRange: ClosedRange<Double>?
    /// How long each source heated the water.
    public let hours: [HeatSource: Double]
    /// Nil if they didn't.
    var panelHours: Double? {
        let parts = [HeatSource.panels, .rodAndPanels].compactMap { hours[$0] }
        return parts.isEmpty ? nil : parts.reduce(0, +)
    }
    public var day: LocalDay { LocalDay(seconds: start) }
    public var middle: Double { (start + end) / 2 }
}

/// The rod's energy, the water's temperature and what heated it, in the levels of detail that the timeline draws.
public struct RodHistory: Equatable, Sendable {
    private struct Sum: Equatable, Sendable {
        var wattHours = 0.0, degrees = 0.0
        var measured: Int32 = 0, readings: Int32 = 0, known: Int32 = 0
        var heated = SIMD8<Int32>()
    }

    /// The water at one moment.
    public struct Water: Equatable, Sendable {
        public let time: Double
        public let degrees: Double
        public let source: HeatSource?
    }

    private let series: RodSeries
    private let sources: [HeatSource?]
    /// Running totals, so that any stretch is a single subtraction.
    private let totals: [Sum]
    public let days: [RodBar]
    public let weeks: [RodBar]
    public let months: [RodBar]

    public init(_ series: RodSeries = RodSeries(), sun: Sunshine = Sunshine()) {
        let sources = HeatSource.label(series, sun)
        var totals = [Sum()]
        totals.reserveCapacity(series.wattHours.count + 1)
        for index in series.wattHours.indices {
            var next = totals[index]
            if let energy = series.wattHours[index] { next.wattHours += Double(energy); next.measured += 1 }
            if let water = series.waterC[index] { next.degrees += Double(water); next.readings += 1 }
            if let source = sources[index] { next.heated[source.rawValue] += 1 }
            if series.waterC[index] != nil || sources[index] != nil { next.known += 1 }
            totals.append(next)
        }
        self.series = series
        self.sources = sources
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

    /// How much of the burner's time between two moments was over at a third. Nil where the water's history has holes, or misses too much of the burner for that much oil.
    func burnerShare(from start: Double, to end: Double, until time: Double, litres: Double) -> Double? {
        // It burns about a litre an hour.
        guard let hours = burnerHours(from: start, to: end), litres <= 2 * hours else { return nil }
        return min(1, (sum(from: start, to: time).hours[.burner] ?? 0) / hours)
    }

    /// How long the boiler heated. Nil if it didn't, or where the water's history has holes.
    func burnerHours(from start: Double, to end: Double) -> Double? {
        coverage(from: start, to: end) >= 0.95 ? sum(from: start, to: end).hours[.burner] : nil
    }

    /// The share of a stretch for which the energy is known.
    func measuredShare(from start: Double, to end: Double) -> Double {
        guard end > start else { return 0 }
        return min(1, Double(total(end).measured - total(start).measured) * RodSeries.length / (end - start))
    }

    func coverage(from start: Double, to end: Double) -> Double {
        let low = Int((start / RodSeries.length).rounded()), high = Int((end / RodSeries.length).rounded())
        guard high > low, low >= series.first, high <= series.end else { return 0 }
        return Double(totals[high - series.first].known - totals[low - series.first].known) / Double(high - low)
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
        let a = total(start), b = total(max(start, end)), heated = b.heated &- a.heated
        return RodBar(
            start: start, end: end, wattHours: b.measured > a.measured ? b.wattHours - a.wattHours : nil,
            waterC: b.readings > a.readings ? (b.degrees - a.degrees) / Double(b.readings - a.readings) : nil,
            hours: Dictionary(uniqueKeysWithValues: HeatSource.allCases.compactMap { source in
                heated[source.rawValue] > 0 ? (source, Double(heated[source.rawValue]) * RodSeries.length / 3600) : nil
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
