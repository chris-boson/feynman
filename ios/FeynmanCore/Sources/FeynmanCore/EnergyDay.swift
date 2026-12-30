import Foundation

/// Energy over some time, in watt-hours.
public struct EnergyAmounts: Codable, Equatable, Sendable {
    public var solar = 0.0
    public var houseFromSolar = 0.0
    public var houseFromBattery = 0.0
    public var houseFromGrid = 0.0
    /// House from grid plus what charged the battery from the grid.
    public var bought = 0.0
    public var fedIn = 0.0
    public var batteryIn = 0.0
    public var batteryOut = 0.0

    public init() {}

    public var house: Double { houseFromSolar + houseFromBattery + houseFromGrid }
    /// Solar that neither the house used directly nor the grid took. It includes losses.
    public var solarToBattery: Double { max(0, solar - houseFromSolar - fedIn) }
    /// The inverter's own definition: the share of the house that didn't come from the grid.
    public var selfSufficiency: Double? { house > 0 ? (1 - houseFromGrid / house) * 100 : nil }
    public var ownUse: Double? { solar > 0 ? min(1, max(0, 1 - fedIn / solar)) * 100 : nil }

    mutating func add(_ row: LogRow, seconds: Double) {
        let hours = seconds / 3600
        let fromSolar = row.houseFromSolarW ?? 0, fromBattery = row.houseFromBatteryW ?? 0
        let fromGrid = row.houseFromGridW ?? 0, inverter = row.inverterW ?? 0, battery = row.batteryW ?? 0
        solar += (row.solarW ?? 0) * hours
        houseFromSolar += fromSolar * hours
        houseFromBattery += fromBattery * hours
        houseFromGrid += fromGrid * hours
        bought += (fromGrid + max(0, -inverter)) * hours
        fedIn += max(0, inverter - fromBattery - fromSolar) * hours
        batteryIn += max(0, -battery) * hours
        batteryOut += max(0, battery) * hours
    }

    public static func + (a: EnergyAmounts, b: EnergyAmounts) -> EnergyAmounts {
        var sum = a
        for path in [\EnergyAmounts.solar, \.houseFromSolar, \.houseFromBattery, \.houseFromGrid, \.bought, \.fedIn, \.batteryIn, \.batteryOut] {
            sum[keyPath: path] += b[keyPath: path]
        }
        return sum
    }
}

public struct EnergyDay: Codable, Equatable, Sendable {
    public let day: LocalDay
    /// The share of the day that the log covers, from 0 to 1.
    public let coverage: Double
    public let amounts: EnergyAmounts
    public let houseByHour: [Double]
    public let solarByHour: [Double]

    public var isComplete: Bool { coverage > 0.9 }
    /// Without values for each hour.
    var isTotal: Bool { houseByHour.isEmpty }

    public init(day: LocalDay, rows: [LogRow]) {
        let durations = InverterLog.durations(rows)
        let hours = Self.hours(rows)
        self.day = day
        coverage = min(1, durations.reduce(0, +) / 86400)
        amounts = hours.reduce(EnergyAmounts(), +)
        houseByHour = hours.map { $0.house.rounded() }
        solarByHour = hours.map { $0.solar.rounded() }
    }

    /// A day of which only the totals are known.
    init(day: LocalDay, total: EnergyAmounts) {
        self.day = day
        coverage = 1
        amounts = total
        houseByHour = []
        solarByHour = []
    }

    /// 24 entries. The hour that the clock change repeats counts twice.
    public static func hours(_ rows: [LogRow]) -> [EnergyAmounts] {
        var hours = Array(repeating: EnergyAmounts(), count: 24)
        for (row, seconds) in zip(rows, InverterLog.durations(rows)) {
            hours[hour(row, seconds)].add(row, seconds: seconds)
        }
        return hours
    }

    private static func hour(_ row: LogRow, _ seconds: Double) -> Int {
        LocalDay.calendar.component(.hour, from: row.time.addingTimeInterval(-seconds / 2))
    }
}
