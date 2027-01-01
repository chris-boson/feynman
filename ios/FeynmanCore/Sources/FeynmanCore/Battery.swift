import Foundation

/// The battery on its way from full to nearly empty, which shows how much it still holds.
public struct BatteryDischarge: Equatable, Sendable {
    /// When it was nearly empty.
    public let time: Double
    /// What it would give from 100 to 0 %, worked out from the part that it went through.
    public let wattHours: Double

}

/// How much the battery held over the years. Single discharges differ by up to a kilowatt-hour, so nothing relies on one alone.
public struct BatteryCapacity: Equatable, Sendable {
    public struct Estimate: Equatable, Sendable {
        public let wattHours: Double
        /// What the modules of that time held when they were new.
        public let whenNew: Double
        /// The discharges in that time. Without any, the value lies between those before and after it.
        public let count: Int
        /// At least a part is from before the first discharge.
        public let isPartlyAssumed: Bool
    }

    struct Modules: Equatable, Sendable {
        let since: Double
        let wattHours: Double
    }

    /// BYD Battery-Box Premium HVS, 2.56 kWh each. The daily totals show when the third one came.
    static let home = [
        Modules(since: LocalDay(year: 2021, month: 12, day: 15).start, wattHours: 5120),
        Modules(since: LocalDay(year: 2023, month: 10, day: 7).start, wattHours: 2560),
    ]

    public let discharges: [BatteryDischarge]
    /// At each discharge, the middle one of the five around it.
    public let trend: [BatteryDischarge]

    private let modules: [Modules]
    /// The share that each module loses in a second.
    private let ageing: Double

    public init(_ discharges: [BatteryDischarge] = []) { self.init(discharges, modules: Self.home) }

    init(_ discharges: [BatteryDischarge], modules: [Modules]) {
        self.discharges = discharges
        self.modules = modules
        let trend = discharges.indices.map { index in
            let near = discharges[max(0, index - 2)...min(discharges.count - 1, index + 2)].map(\.wattHours).sorted()
            let middle = near.count / 2
            return BatteryDischarge(time: discharges[index].time, wattHours: near.count % 2 == 1 ? near[middle] : (near[middle - 1] + near[middle]) / 2)
        }
        self.trend = trend
        // The same for all, so that the assumed line ends where the measured one begins.
        let first = trend.first, before = modules.filter { $0.since < first?.time ?? 0 }
        let age = before.reduce(0) { $0 + $1.wattHours * ((first?.time ?? 0) - $1.since) }
        ageing = age > 0 ? max(0, (before.reduce(0) { $0 + $1.wattHours } - (first?.wattHours ?? 0)) / age) : 0
    }

    /// Before the first discharge there are only daily totals, so these are the modules' sizes with even ageing. One line for each set of modules.
    public var assumed: [[BatteryDischarge]] {
        guard let end = trend.first?.time else { return [] }
        let starts = modules.map(\.since).filter { $0 < end }
        return zip(starts, starts.dropFirst().map { $0 - 1 } + [end - 1]).map { start, end in
            [start, end].map { BatteryDischarge(time: $0, wattHours: value(at: $0)) }
        }
    }

    /// The mean over a stretch of time, up to now. Nil before there was a battery, and without any discharge.
    public func estimate(from start: Double, to end: Double, now: Double = Date.now.timeIntervalSince1970) -> Estimate? {
        guard let first = trend.first else { return nil }
        let start = max(start, min(first.time, modules.first?.since ?? first.time)), end = min(end, now)
        guard start <= end else { return nil }
        // New modules are a step, which has two sides.
        let corners = modules.flatMap { [$0.since - 1, $0.since] } + [first.time - 1] + trend.map(\.time)
        let times = [start] + corners.filter { $0 > start && $0 < end }.sorted() + [end]
        func mean(_ value: (Double) -> Double) -> Double {
            guard end > start else { return value(start) }
            return zip(times, times.dropFirst()).reduce(0) { $0 + (value($1.0) + value($1.1)) / 2 * ($1.1 - $1.0) } / (end - start)
        }
        return Estimate(
            wattHours: mean(value), whenNew: mean { time in installed(at: time).reduce(0) { $0 + $1.wattHours } },
            count: discharges.filter { $0.time >= start && $0.time <= end }.count, isPartlyAssumed: start < first.time
        )
    }

    private func installed(at time: Double) -> [Modules] { modules.filter { $0.since <= time } }

    /// Assumed before the first discharge, then on the line from one to the next, and level after the last one.
    private func value(at time: Double) -> Double {
        guard let next = trend.firstIndex(where: { $0.time > time }) else { return trend[trend.count - 1].wattHours }
        guard next > 0 else { return installed(at: time).reduce(0) { $0 + $1.wattHours * (1 - ageing * (time - $1.since)) } }
        let a = trend[next - 1], b = trend[next]
        return a.wattHours + (b.wattHours - a.wattHours) * (time - a.time) / (b.time - a.time)
    }
}

/// Finds whole discharges. The inverter's percentages are too rough to work with parts of one.
struct BatteryLog {
    private static let full = 99.0
    private static let empty = 6.0
    /// More sun than that on the way, and the losses would count.
    private static let mostCharged = 300.0

    private(set) var days: [LocalDay] = []
    private(set) var discharges: [BatteryDischarge] = []
    /// Watt-hours out and in since it was last full. Nil while it isn't on its way down from there.
    private var run: (from: Double, out: Double, charged: Double)?
    private var last: Date?

    mutating func add(_ day: LocalDay, _ rows: [LogRow]) {
        days.append(day)
        for (row, seconds) in zip(rows, InverterLog.durations(rows)) {
            if let last, row.time.timeIntervalSince(last) > 900 { run = nil }
            last = row.time
            guard let percent = row.batteryPercent, let watts = row.batteryW else { continue }
            if percent >= Self.full {
                run = (percent, 0, 0)
                continue
            }
            guard var current = run else { continue }
            let energy = watts * seconds / 3600
            if energy > 0 { current.out += energy } else { current.charged -= energy }
            run = current.charged > Self.mostCharged ? nil : current
            if run != nil, percent <= Self.empty {
                discharges.append(BatteryDischarge(time: row.time.timeIntervalSince1970, wattHours: (current.out - current.charged) / (current.from - percent) * 100))
                run = nil
            }
        }
    }
}
