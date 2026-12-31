import Foundation

/// The battery on its way from full to nearly empty, which shows how much it still holds.
public struct BatteryDischarge: Equatable, Sendable {
    /// A BYD Battery-Box Premium HVS with three modules, when new.
    public static let originalWattHours = 7680.0

    /// When it was nearly empty.
    public let time: Double
    /// What it would give from 100 to 0 %, worked out from the part that it went through.
    public let wattHours: Double

    /// The middle one of the last five, because a single one varies by several percent.
    public static func usable(_ discharges: [BatteryDischarge]) -> Double? {
        let last = discharges.suffix(5).map(\.wattHours).sorted()
        return last.isEmpty ? nil : last[last.count / 2]
    }

    /// The same at each of them.
    public static func trend(_ discharges: [BatteryDischarge]) -> [BatteryDischarge] {
        discharges.indices.map { BatteryDischarge(time: discharges[$0].time, wattHours: usable(Array(discharges[...$0]))!) }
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
