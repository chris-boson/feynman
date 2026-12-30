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
}

public struct RodBar: Equatable, Sendable {
    public let start: Double
    public let end: Double
    /// Nil where my-PV has no values.
    public let wattHours: Double?
    /// The mean temperature of the water.
    public let waterC: Double?
    /// How long each source heated the water.
    public let hours: [HeatSource: Double]
    public var day: LocalDay { LocalDay(seconds: start) }
    public var middle: Double { (start + end) / 2 }
}

/// The rod's energy, the water's temperature and what heated it, in the levels of detail that the timeline draws.
public struct RodHistory: Equatable, Sendable {
    private struct Sum: Equatable, Sendable {
        var wattHours = 0.0, degrees = 0.0
        var measured: Int32 = 0, readings: Int32 = 0
        var heated = SIMD4<Int32>()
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

    public init(_ series: RodSeries = RodSeries()) {
        let sources = HeatSource.label(series)
        var totals = [Sum()]
        totals.reserveCapacity(series.wattHours.count + 1)
        for index in series.wattHours.indices {
            var next = totals[index]
            if let energy = series.wattHours[index] { next.wattHours += Double(energy); next.measured += 1 }
            if let water = series.waterC[index] { next.degrees += Double(water); next.readings += 1 }
            if let source = sources[index] { next.heated[source.rawValue] += 1 }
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
                bars.append(Self.bar(totals, series.first, start.timeIntervalSince1970, end.timeIntervalSince1970))
                start = end
            }
            return bars
        }
        days = bars(.day)
        weeks = bars(.weekOfYear)
        months = bars(.month)
    }

    public var first: LocalDay? { totals.count > 1 ? LocalDay(seconds: Double(series.first) * RodSeries.length) : nil }

    /// Rounded to whole quarter hours.
    public func sum(from start: Double, to end: Double) -> RodBar { Self.bar(totals, series.first, start, end) }

    /// How much of the burner's time between two moments was over at a third. Nil where the water's history has holes or no burner.
    func burnerShare(from start: Double, to end: Double, until time: Double) -> Double? {
        guard coverage(from: start, to: end) >= 0.95, let hours = sum(from: start, to: end).hours[.burner] else { return nil }
        return min(1, (sum(from: start, to: time).hours[.burner] ?? 0) / hours)
    }

    private func coverage(from start: Double, to end: Double) -> Double {
        let low = Int((start / RodSeries.length).rounded()), high = Int((end / RodSeries.length).rounded())
        guard high > low, low >= series.first, high <= series.end else { return 0 }
        return Double(totals[high - series.first].readings - totals[low - series.first].readings) / Double(high - low)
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

/// Copies the rod's history from the cloud to the phone, newest first.
public actor RodStore {
    public typealias Fetch = @Sendable (_ first: LocalDay, _ last: LocalDay) async throws -> [Int: RodSample]

    private struct State: Codable {
        var series = RodSeries()
        var oldest: LocalDay?
        var newest: LocalDay?
        var emptyInARow = 0
    }

    // The rod's own history has a gap of seven months.
    private static let enoughEmpty = 9

    private let file: URL
    private var state: State

    /// - Parameter seed: values that came with the app, for its first start.
    public init(directory: URL, seed: @autoclosure () -> [Int: RodSample] = [:]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appending(path: "quarter-hours.json")
        // Earlier versions kept whole hours, or came with a quarter of the rod's energy.
        for old in ["rod.json", "quarters.json"] { try? FileManager.default.removeItem(at: directory.appending(path: old)) }
        if let saved = try? JSONDecoder().decode(State.self, from: Data(contentsOf: file)) {
            state = saved
        } else {
            let seed = seed()
            state = State()
            state.series.merge(seed)
            if let first = seed.keys.min(), let last = seed.keys.max() {
                state.oldest = LocalDay(seconds: Double(first) * RodSeries.length)
                state.newest = LocalDay(seconds: Double(last) * RodSeries.length)
            }
        }
    }

    public var series: RodSeries { state.series }
    public var isComplete: Bool { state.emptyInARow >= Self.enoughEmpty }

    /// Everything since the last time, including the last day again, because it wasn't over.
    public func loadNew(until today: LocalDay = LocalDay(.now), using fetch: Fetch) async throws {
        var first = state.newest ?? today.adding(1 - RodCloud.longest)
        repeat {
            let last = min(today, first.adding(RodCloud.longest - 1))
            state.series.merge(try await fetch(first, last))
            if state.oldest == nil { state.oldest = first }
            state.newest = last
            try save()
            first = last.adding(1)
        } while first <= today
    }

    /// One stretch further back. Call it until `isComplete`.
    public func loadOlder(using fetch: Fetch) async throws {
        guard let oldest = state.oldest, !isComplete else { return }
        let first = oldest.adding(-RodCloud.longest)
        let samples = try await fetch(first, oldest.adding(-1))
        state.series.merge(samples)
        state.emptyInARow = samples.isEmpty ? state.emptyInARow + 1 : 0
        state.oldest = first
        try save()
    }

    private func save() throws { try JSONEncoder().encode(state).write(to: file, options: .atomic) }
}
