import Foundation

/// One row of the inverter's five-minute log: the mean power since the previous row.
public struct LogRow: Equatable, Sendable {
    public var time: Date
    public var solarW: Double?
    /// Positive = discharging.
    public var batteryW: Double?
    public var batteryPercent: Double?
    public var houseFromBatteryW: Double?
    public var houseFromSolarW: Double?
    public var houseFromGridW: Double?
    /// Inverter output; negative while it charges the battery from the grid.
    public var inverterW: Double?
    public var houseW: Double?

    public init(
        time: Date, solarW: Double? = nil, batteryW: Double? = nil, batteryPercent: Double? = nil,
        houseFromBatteryW: Double? = nil, houseFromSolarW: Double? = nil, houseFromGridW: Double? = nil,
        inverterW: Double? = nil, houseW: Double? = nil
    ) {
        self.time = time
        self.solarW = solarW
        self.batteryW = batteryW
        self.batteryPercent = batteryPercent
        self.houseFromBatteryW = houseFromBatteryW
        self.houseFromSolarW = houseFromSolarW
        self.houseFromGridW = houseFromGridW
        self.inverterW = inverterW
        self.houseW = houseW
    }

    /// The same order as the web version's day cache, so its files can be taken over.
    init?(packed: [Double?]) {
        guard packed.count >= 9, let milliseconds = packed[0] else { return nil }
        self.init(
            time: Date(timeIntervalSince1970: milliseconds / 1000), solarW: packed[1], batteryW: packed[2],
            batteryPercent: packed[3], houseFromBatteryW: packed[4], houseFromSolarW: packed[5],
            houseFromGridW: packed[6], inverterW: packed[7], houseW: packed[8]
        )
    }

    var packed: [Double?] {
        [(time.timeIntervalSince1970 * 1000).rounded(), solarW, batteryW, batteryPercent, houseFromBatteryW, houseFromSolarW,
         houseFromGridW, inverterW, houseW]
    }
}

public enum InverterLog {
    static let interval = 300.0

    /// Column meanings were checked against the inverter's own totals; see docs/home-energy-plan.md.
    public static func parse(_ text: String) -> [LogRow] {
        let lines = text.split(whereSeparator: \.isNewline)
        guard let header = lines.firstIndex(where: { $0.hasPrefix("Zeit\t") }) else { return [] }
        var columns: [String: Int] = [:]
        for (index, name) in lines[header].split(separator: "\t", omittingEmptySubsequences: false).enumerated() {
            columns[name.trimmingCharacters(in: .whitespaces)] = index
        }

        return lines[(header + 1)...].compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            func value(_ column: String) -> Double? {
                guard let index = columns[column], index < fields.count else { return nil }
                return Double(fields[index].trimmingCharacters(in: .whitespaces))
            }
            func sum(_ names: String...) -> Double? {
                let known = names.compactMap(value)
                return known.isEmpty ? nil : known.reduce(0, +)
            }
            guard let time = value("Zeit") else { return nil }
            let row = LogRow(
                time: Date(timeIntervalSince1970: time), solarW: sum("DC1 P", "DC2 P"), batteryW: value("DC3 P"),
                batteryPercent: value("SOC H"), houseFromBatteryW: value("HC1 P"), houseFromSolarW: value("HC2 P"),
                houseFromGridW: value("HC3 P"), inverterW: sum("AC1 P", "AC2 P", "AC3 P"), houseW: value("SH1 P")
            )
            // Every two hours a row carries only lifetime counters.
            return row.packed.dropFirst().contains { $0 != nil } ? row : nil
        }
    }

    /// The seconds that each row's mean covers. After a gap only the row's own five minutes are known.
    static func durations(_ rows: [LogRow]) -> [Double] {
        rows.indices.map { index in
            guard index > 0 else { return interval }
            let seconds = rows[index].time.timeIntervalSince(rows[index - 1].time)
            return seconds <= 0 || seconds > 1.5 * interval ? interval : seconds
        }
    }

    /// The row logged at 00:00:07 describes 23:55 to 00:00, so a row belongs to the day of its interval's middle.
    static func byDay(_ rows: [LogRow]) -> [LocalDay: [LogRow]] {
        Dictionary(grouping: zip(rows, durations(rows))) { LocalDay($0.time.addingTimeInterval(-$1 / 2)) }
            .mapValues { $0.map(\.0) }
    }
}
