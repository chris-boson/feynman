import Foundation

/// Mean power over a few minutes of one day, split so that the parts can be stacked.
public struct DayPoint: Equatable, Sendable, Identifiable {
    /// Hours since midnight by the clock, at the middle of the interval.
    public let hour: Double
    public let directW: Double
    public let dischargingW: Double
    public let gridW: Double
    public let chargingW: Double
    public let fedInW: Double
    public let batteryPercent: Double?

    public var id: Double { hour }
    public var houseW: Double { directW + dischargingW + gridW }
    public var stackedW: Double { houseW + chargingW + fedInW }
}

public enum DayCurve {
    /// - Parameter minutes: a divisor of 60. Every row would be more than the screen can show.
    public static func points(_ rows: [LogRow], minutes: Int = 10) -> [DayPoint] {
        let durations = InverterLog.durations(rows)
        let slots = Dictionary(grouping: zip(rows, durations)) { row, seconds in
            let middle = row.time.addingTimeInterval(-seconds / 2)
            let clock = LocalDay.calendar.dateComponents([.hour, .minute], from: middle)
            return (clock.hour! * 60 + clock.minute!) / minutes
        }
        return slots.sorted { $0.key < $1.key }.map { slot, entries in
            let rows = entries.map(\.0)
            func mean(_ value: (LogRow) -> Double) -> Double { rows.map(value).reduce(0, +) / Double(rows.count) }
            return DayPoint(
                hour: (Double(slot) + 0.5) * Double(minutes) / 60,
                directW: mean { $0.houseFromSolarW ?? 0 },
                dischargingW: mean { $0.houseFromBatteryW ?? 0 },
                gridW: mean { $0.houseFromGridW ?? 0 },
                chargingW: mean { max(0, -($0.batteryW ?? 0)) },
                fedInW: mean { max(0, ($0.inverterW ?? 0) - ($0.houseFromBatteryW ?? 0) - ($0.houseFromSolarW ?? 0)) },
                batteryPercent: rows.compactMap(\.batteryPercent).last
            )
        }
    }

    /// The top of a chart that fits the value, and round steps below it.
    public static func scale(for highest: Double) -> (top: Double, step: Double) {
        let step = [0.25, 0.5, 1, 2, 2.5, 5, 10].first { highest <= $0 * 4 } ?? 20
        return (max(1, (highest / step).rounded(.up)) * step, step)
    }
}
