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
    /// The heating rod replaces oil, so the house's values above leave it out. Zero where nobody measured it.
    public var rodFromSolar = 0.0
    public var rodFromBattery = 0.0
    public var rodFromGrid = 0.0

    // Files hold what the inverter says, and it doesn't know the rod.
    private enum CodingKeys: String, CodingKey {
        case solar, houseFromSolar, houseFromBattery, houseFromGrid, bought, fedIn, batteryIn, batteryOut
    }

    static let parts = [
        \EnergyAmounts.solar, \.houseFromSolar, \.houseFromBattery, \.houseFromGrid, \.bought, \.fedIn, \.batteryIn, \.batteryOut,
        \.rodFromSolar, \.rodFromBattery, \.rodFromGrid,
    ]

    public init() {}

    public var house: Double { houseFromSolar + houseFromBattery + houseFromGrid }
    public var rod: Double { rodFromSolar + rodFromBattery + rodFromGrid }
    /// Solar that was neither used directly nor fed in. It includes losses.
    public var solarToBattery: Double { max(0, solar - houseFromSolar - rodFromSolar - fedIn) }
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
        for path in Self.parts {
            sum[keyPath: path] += b[keyPath: path]
        }
        return sum
    }
}

public struct EnergyDay: Codable, Equatable, Sendable {
    public let day: LocalDay
    /// The share of the day that the log covers, from 0 to 1.
    public let coverage: Double
    public private(set) var amounts: EnergyAmounts
    public private(set) var houseByHour: [Double]
    public let solarByHour: [Double]
    /// Otherwise its energy is still part of the house.
    private(set) var isRodKnown = false

    private enum CodingKeys: String, CodingKey { case day, coverage, amounts, houseByHour, solarByHour }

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

    /// Takes the heating rod out of what the house used.
    public func separated(from rod: RodHistory, _ sum: FlowSum) -> EnergyDay {
        guard rod.wattHours(from: day.start, to: day.adding(1).start) != nil else { return self }
        var result = self
        result.isRodKnown = true
        let separate = sum.amounts
        result.amounts.houseFromSolar -= separate.rodFromSolar
        result.amounts.houseFromBattery -= separate.rodFromBattery
        result.amounts.houseFromGrid -= separate.rodFromGrid
        result.amounts.rodFromSolar = separate.rodFromSolar
        result.amounts.rodFromBattery = separate.rodFromBattery
        result.amounts.rodFromGrid = separate.rodFromGrid
        guard !isTotal else { return result }
        for start in stride(from: day.start, to: day.adding(1).start, by: 3600) {
            let hour = LocalDay.calendar.component(.hour, from: Date(timeIntervalSince1970: start))
            result.houseByHour[hour] = max(0, result.houseByHour[hour] - (rod.wattHours(from: start, to: start + 3600) ?? 0))
        }
        return result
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
