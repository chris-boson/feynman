import Foundation

/// The battery on its way from full to nearly empty, which shows how much it still holds.
public struct BatteryDischarge: Equatable, Sendable {
    /// A BYD Battery-Box Premium HVS with three modules, when new.
    public static let originalWattHours = 7680.0

    /// When it was nearly empty.
    public let time: Double
    /// What it would give from 100 to 0 %, worked out from the part that it went through.
    public let wattHours: Double

}

/// How much the battery held over the years. Single discharges differ by up to a kilowatt-hour, so nothing relies on one alone.
public struct BatteryCapacity: Equatable, Sendable {
    public struct Estimate: Equatable, Sendable {
        public let wattHours: Double
        /// The discharges in that time. Without any, the value lies between those before and after it.
        public let count: Int
    }

    public let discharges: [BatteryDischarge]
    /// At each discharge, the middle one of the five around it.
    public let trend: [BatteryDischarge]

    public init(_ discharges: [BatteryDischarge] = []) {
        self.discharges = discharges
        trend = discharges.indices.map { index in
            let near = discharges[max(0, index - 2)...min(discharges.count - 1, index + 2)].map(\.wattHours).sorted()
            let middle = near.count / 2
            return BatteryDischarge(time: discharges[index].time, wattHours: near.count % 2 == 1 ? near[middle] : (near[middle - 1] + near[middle]) / 2)
        }
    }

    /// The trend's mean over a stretch of time, up to now. Nil before the first discharge.
    public func estimate(from start: Double, to end: Double, now: Double = Date.now.timeIntervalSince1970) -> Estimate? {
        guard let first = trend.first else { return nil }
        let start = max(start, first.time), end = min(end, now)
        guard start <= end else { return nil }
        let times = [start] + trend.map(\.time).filter { $0 > start && $0 < end } + [end]
        var area = 0.0
        for (a, b) in zip(times, times.dropFirst()) { area += (value(at: a) + value(at: b)) / 2 * (b - a) }
        return Estimate(wattHours: end > start ? area / (end - start) : value(at: start), count: discharges.filter { $0.time >= start && $0.time <= end }.count)
    }

    /// On the line from one discharge to the next, and level after the last one.
    private func value(at time: Double) -> Double {
        guard let next = trend.firstIndex(where: { $0.time > time }) else { return trend[trend.count - 1].wattHours }
        guard next > 0 else { return trend[0].wattHours }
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
