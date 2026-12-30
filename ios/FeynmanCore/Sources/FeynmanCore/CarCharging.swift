import Foundation

/// Recognizes the car in the log, which only knows the whole house.
///
/// The car draws at least about 4.1 kW and holds its level for long. The heating rod and the rest of the house
/// together stay below that. Checked by pattern, not against a meter of the car, so it is an estimate.
enum CarCharging {
    private static let leastHouseW = 3950.0
    private static let baseLoadW = 250.0
    private static let leastSeconds = 1200.0
    /// So many smaller rows in between don't end a charge.
    private static let bridgedRows = 2

    /// The car's mean power in each row.
    static func watts(_ rows: [LogRow], _ durations: [Double]) -> [Double] {
        var watts = Array(repeating: 0.0, count: rows.count)
        for run in runs(rows) where isCar(run, rows, durations) {
            for index in run where house(rows[index]) >= leastHouseW { watts[index] = house(rows[index]) - baseLoadW }
        }
        return watts
    }

    private static func house(_ row: LogRow) -> Double { row.houseW ?? 0 }

    private static func runs(_ rows: [LogRow]) -> [ClosedRange<Int>] {
        var runs: [ClosedRange<Int>] = []
        for index in rows.indices where house(rows[index]) >= leastHouseW {
            // Rows that are missing count as smaller ones.
            let longest = Double(bridgedRows + 1) * 1.1 * InverterLog.interval
            if let last = runs.last, index - last.upperBound <= bridgedRows + 1,
               rows[index].time.timeIntervalSince(rows[last.upperBound].time) <= longest {
                runs[runs.count - 1] = last.lowerBound...index
            } else {
                runs.append(index...index)
            }
        }
        return runs
    }

    private static func isCar(_ run: ClosedRange<Int>, _ rows: [LogRow], _ durations: [Double]) -> Bool {
        // A second of drift in the inverter's clock mustn't decide.
        guard run.map({ durations[$0] }).reduce(0, +) >= leastSeconds - 30 else { return false }
        let steady = run.dropFirst().filter { abs(house(rows[$0]) - house(rows[$0 - 1])) < 200 }.count
        guard 2 * steady >= run.count else { return false }
        // The heating rod leaves nothing to feed in, unless something else is on as well, such as the oven.
        let fedIn = median(run.map { max(0, (rows[$0].inverterW ?? 0) - (rows[$0].houseFromBatteryW ?? 0) - (rows[$0].houseFromSolarW ?? 0)) })
        return !(fedIn > 100 && median(run.map { house(rows[$0]) }) < 5500)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
