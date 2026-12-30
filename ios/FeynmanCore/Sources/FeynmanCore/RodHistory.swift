import Foundation

/// Every hour of the rod's history, without gaps in the numbering.
public struct RodSeries: Codable, Equatable, Sendable {
    private(set) var first = 0
    private(set) var wattHours: [Float?] = []
    private(set) var waterC: [Float?] = []

    public init() {}

    mutating func merge(_ hours: [Int: RodHour]) {
        guard let low = hours.keys.min(), let high = hours.keys.max() else { return }
        if wattHours.isEmpty { first = low }
        let before = max(0, first - low), after = max(0, high - (first + wattHours.count) + 1)
        if before + after > 0 {
            func extended(_ values: [Float?]) -> [Float?] { Array(repeating: nil, count: before) + values + Array(repeating: nil, count: after) }
            wattHours = extended(wattHours)
            waterC = extended(waterC)
            first -= before
        }
        for (hour, values) in hours {
            wattHours[hour - first] = values.wattHours.map { Float($0) }
            waterC[hour - first] = values.waterC.map { Float($0) }
        }
    }
}

public struct RodBar: Equatable, Sendable {
    public let start: Double
    public let end: Double
    /// Nil where my-PV has no values.
    public let wattHours: Double?
    /// The mean temperature of the water.
    public let waterC: Double?
    public var day: LocalDay { LocalDay(seconds: start) }
    public var middle: Double { (start + end) / 2 }
}

/// The rod's energy and the water's temperature in the levels of detail that the timeline draws.
public struct RodHistory: Equatable, Sendable {
    private struct Sum: Equatable, Sendable {
        var wattHours = 0.0, hours = 0
        var degrees = 0.0, readings = 0
    }

    private let firstHour: Int
    /// Running totals, so that any stretch is a single subtraction.
    private let totals: [Sum]
    public let days: [RodBar]
    public let weeks: [RodBar]
    public let months: [RodBar]

    public init(_ series: RodSeries = RodSeries()) {
        var totals = [Sum()]
        totals.reserveCapacity(series.wattHours.count + 1)
        for (energy, water) in zip(series.wattHours, series.waterC) {
            var next = totals[totals.count - 1]
            if let energy { next.wattHours += Double(energy); next.hours += 1 }
            if let water { next.degrees += Double(water); next.readings += 1 }
            totals.append(next)
        }
        firstHour = series.first
        self.totals = totals
        let first = series.first
        func bars(_ unit: Calendar.Component) -> [RodBar] {
            guard totals.count > 1 else { return [] }
            var bars: [RodBar] = []
            var start = LocalDay.calendar.dateInterval(of: unit, for: Date(timeIntervalSince1970: Double(first) * 3600))!.start
            while start.timeIntervalSince1970 < Double(first + totals.count - 1) * 3600 {
                let end = LocalDay.calendar.date(byAdding: unit, value: 1, to: start)!
                bars.append(Self.bar(totals, first, start.timeIntervalSince1970, end.timeIntervalSince1970))
                start = end
            }
            return bars
        }
        days = bars(.day)
        weeks = bars(.weekOfYear)
        months = bars(.month)
    }

    public var first: LocalDay? { totals.count > 1 ? LocalDay(seconds: Double(firstHour) * 3600) : nil }

    /// Rounded to whole hours.
    public func sum(from start: Double, to end: Double) -> RodBar { Self.bar(totals, firstHour, start, end) }

    public func bars(_ detail: Detail, in viewport: Viewport) -> [RodBar] {
        let all: [RodBar]
        switch detail {
        case .tenMinutes, .hours:
            let low = max(firstHour, Int((viewport.start / 3600).rounded(.down)) - 1)
            let high = min(firstHour + totals.count - 1, Int((viewport.end / 3600).rounded(.up)) + 1)
            return low < high ? (low..<high).map { Self.bar(totals, firstHour, Double($0) * 3600, Double($0 + 1) * 3600) } : []
        case .days: all = days
        case .weeks: all = weeks
        case .months: all = months
        }
        // One more on each side, so that a line reaches the edges.
        let margin = all.first.map { $0.end - $0.start } ?? 0
        return all.filter { $0.end > viewport.start - margin && $0.start < viewport.end + margin }
    }

    private static func bar(_ totals: [Sum], _ first: Int, _ start: Double, _ end: Double) -> RodBar {
        func total(_ time: Double) -> Sum { totals[min(totals.count - 1, max(0, Int((time / 3600).rounded()) - first))] }
        let a = total(start), b = total(max(start, end))
        return RodBar(
            start: start, end: end, wattHours: b.hours > a.hours ? b.wattHours - a.wattHours : nil,
            waterC: b.readings > a.readings ? (b.degrees - a.degrees) / Double(b.readings - a.readings) : nil
        )
    }
}

/// Copies the rod's history from the cloud to the phone, newest first.
public actor RodStore {
    public typealias Fetch = @Sendable (_ first: LocalDay, _ last: LocalDay) async throws -> [Int: RodHour]

    private struct State: Codable {
        var series = RodSeries()
        var oldest: LocalDay?
        var newest: LocalDay?
        var emptyInARow = 0
    }

    // The rod's own history has a gap of seven months.
    private static let enoughEmpty = 3

    private let file: URL
    private var state: State

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appending(path: "rod.json")
        state = (try? JSONDecoder().decode(State.self, from: Data(contentsOf: file))) ?? State()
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
        let hours = try await fetch(first, oldest.adding(-1))
        state.series.merge(hours)
        state.emptyInARow = hours.isEmpty ? state.emptyInARow + 1 : 0
        state.oldest = first
        try save()
    }

    private func save() throws { try JSONEncoder().encode(state).write(to: file, options: .atomic) }
}
