import Foundation

/// What a kilowatt-hour from the grid costs from some day on, in euros.
public struct Tariff: Codable, Equatable, Sendable {
    /// Hours of the clock at home. It may span midnight.
    public struct Night: Codable, Equatable, Sendable {
        public var perKWh: Double
        public var fromHour: Int
        public var untilHour: Int

        public init(perKWh: Double, fromHour: Int, untilHour: Int) {
            self.perKWh = perKWh
            self.fromHour = fromHour
            self.untilHour = untilHour
        }

        func contains(_ hour: Int) -> Bool {
            fromHour < untilHour ? (fromHour..<untilHour).contains(hour) : hour >= fromHour || hour < untilHour
        }
    }

    /// Nil for the one that was there before all others.
    public var from: LocalDay?
    public var perKWh: Double
    public var night: Night?
    public var perMonth: Double?
    public var isEstimate: Bool

    public init(from: LocalDay? = nil, perKWh: Double, night: Night? = nil, perMonth: Double? = nil, isEstimate: Bool = false) {
        self.from = from
        self.perKWh = perKWh
        self.night = night
        self.perMonth = perMonth
        self.isEstimate = isEstimate
    }
}

public struct EnergyPrices: Codable, Equatable, Sendable {
    public var tariffs: [Tariff]
    public var feedInPerKWh: Double?
    /// Of the oil that the heating rod replaces.
    public var oilPerLitre: Double?

    public init(tariffs: [Tariff] = [], feedInPerKWh: Double? = nil, oilPerLitre: Double? = nil) {
        self.oilPerLitre = oilPerLitre
        self.tariffs = tariffs
        self.feedInPerKWh = feedInPerKWh
    }

    /// Oldest first.
    public var ordered: [Tariff] {
        tariffs.sorted { a, b in
            guard let second = b.from else { return false }
            return a.from.map { $0 < second } ?? true
        }
    }

    /// The keyboard of a German iPhone only has a comma.
    public static func number(_ text: String) -> Double? {
        let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        return value.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
}

/// Euros, and the energy that they were paid for.
public struct CostSum: Equatable, Sendable {
    fileprivate var values = SIMD32<Double>()

    public init() {}

    fileprivate init(_ flow: FlowSum, _ tariff: Tariff, isNight: Bool, standing: Double, feedIn: Double, oil: Double, isEstimate: Bool) {
        let amounts = flow.amounts, price = isNight ? tariff.night?.perKWh ?? tariff.perKWh : tariff.perKWh
        values[isNight ? 1 : 0] = amounts.bought
        values[isNight ? 3 : 2] = amounts.bought / 1000 * price
        values[4] = standing
        // Without solar, oil would heat what the rod does.
        let replacedOil = amounts.rod / HeatBar.wattHoursPerLitre
        values[5] = amounts.house / 1000 * price + replacedOil * oil
        values[14] = amounts.rodFromSolar
        values[15] = amounts.rodFromBattery
        values[16] = amounts.rodFromGrid
        values[17] = (amounts.rodFromGrid * price + (amounts.rodFromSolar + amounts.rodFromBattery) * feedIn) / 1000
        values[18] = replacedOil * oil
        let chargedFromGrid = min(amounts.batteryIn, max(0, amounts.bought - amounts.houseFromGrid - amounts.rodFromGrid))
        values[19] = amounts.houseFromBattery / 1000 * price + amounts.rodFromBattery / HeatBar.wattHoursPerLitre * oil
        values[20] = (chargedFromGrid * price + (amounts.batteryIn - chargedFromGrid) * feedIn) / 1000
        values[21] = amounts.batteryIn
        values[22] = amounts.houseFromBattery + amounts.rodFromBattery
        values[6] = amounts.fedIn / 1000 * feedIn
        values[7] = isEstimate ? 1 : 0
        guard flow.car > 0 else { return }
        values[8] = flow.carFromSolar
        values[9] = flow.carFromBattery
        values[isNight ? 11 : 10] = flow.carFromGrid
        // What came from the roof could have been fed in instead.
        values[12] = (flow.carFromGrid * price + (flow.carFromSolar + flow.carFromBattery) * feedIn) / 1000
        // Without sun, the car would charge at the cheapest time.
        values[13] = flow.carFromSolar / 1000 * (min(tariff.perKWh, tariff.night?.perKWh ?? .infinity) - feedIn)
    }

    public var normalWattHours: Double { values[0] }
    public var nightWattHours: Double { values[1] }
    public var normal: Double { values[2] }
    public var night: Double { values[3] }
    public var standing: Double { values[4] }
    public var fedIn: Double { values[6] }
    public var paid: Double { normal + night + standing }
    /// Had the house bought everything at the moment when it used it, and burned oil instead of using the rod.
    public var withoutSolar: Double { values[5] + standing }
    public var saved: Double { withoutSolar - paid + fedIn }
    /// Estimated, see `CarCharging`.
    public var car: CarCost {
        CarCost(
            fromSolar: values[8], fromBattery: values[9], fromGrid: values[10], fromGridAtNight: values[11],
            euros: values[12], savedBySolar: values[13]
        )
    }
    public var rod: RodCost {
        RodCost(fromSolar: values[14], fromBattery: values[15], fromGrid: values[16], electricity: values[17], oil: values[18])
    }
    public var battery: BatterySaving {
        BatterySaving(charged: values[21], givenBack: values[22], replaced: values[19], charging: values[20])
    }
    /// At least a part of it.
    public var isEstimate: Bool { values[7] > 0 }
    /// A house always uses something.
    public var hasValues: Bool { values[5] > 0 }
}

/// Watt-hours that went into the car, and what they cost.
public struct CarCost: Equatable, Sendable {
    public let fromSolar: Double
    public let fromBattery: Double
    /// At the normal price.
    public let fromGrid: Double
    public let fromGridAtNight: Double
    /// Including what its solar would have earned.
    public let euros: Double
    /// Against charging the solar part from the grid at the lowest price instead.
    public let savedBySolar: Double

    public var wattHours: Double { fromSolar + fromBattery + fromGrid + fromGridAtNight }
    public var perKWh: Double? { wattHours > 0 ? euros / wattHours * 1000 : nil }
}

/// What the heating rod used, and the oil that it saved.
public struct RodCost: Equatable, Sendable {
    /// Watt-hours.
    public let fromSolar: Double
    public let fromBattery: Double
    public let fromGrid: Double
    /// Euros, including what its solar would have earned.
    public let electricity: Double
    public let oil: Double

    public var wattHours: Double { fromSolar + fromBattery + fromGrid }
    public var litres: Double { wattHours / HeatBar.wattHoursPerLitre }
    public var saved: Double { oil - electricity }
}

public struct BatterySaving: Equatable, Sendable {
    /// Watt-hours into the battery, and those that reached the house and the rod.
    public let charged: Double
    public let givenBack: Double
    /// Euros for grid power and oil that weren't needed.
    public let replaced: Double
    /// What its charge cost, or would have earned.
    public let charging: Double

    public var saved: Double { replaced - charging }
    /// In percent. Only right over a longer time, because the battery may be fuller at the end than at the start.
    public var efficiency: Double? { charged > 0 ? givenBack / charged * 100 : nil }
}

/// Running totals per hour, so that any stretch of the history is a single subtraction.
public struct CostSeries: Equatable, Sendable {
    private let first: Int
    private let totals: [CostSum]

    /// Nil without a price.
    public init?(_ history: FlowHistory, _ prices: EnergyPrices) {
        let tariffs = prices.ordered, hours = history.hours
        guard let earliest = tariffs.first else { return nil }
        let start = Int(((history.days.first?.start ?? 0) / 3600).rounded()), end = hours.first + hours.slots.count
        var totals = [CostSum()]
        var month: (first: LocalDay, hours: Double)?
        for bar in history.days {
            let day = bar.day, onlyTotal = history.hasOnlyTotals(at: bar.start)
            let tariff = tariffs.last { $0.from.map { $0 <= day } ?? true } ?? earliest
            let monthStart = LocalDay(year: day.year, month: day.month, day: 1)
            if month?.first != monthStart { month = (monthStart, (monthStart.adding(1, .month).start - monthStart.start) / 3600) }
            let standing = (tariff.perMonth ?? 0) / month!.hours
            let begin = Int((bar.start / 3600).rounded()), count = Int(((bar.end - bar.start) / 3600).rounded())
            for index in 0..<count {
                let hour = begin + index
                guard onlyTotal || hour < end else { break }
                // Only the days on which the clock changes need the slow way.
                let clock = count == 24 ? index : LocalDay.calendar.component(.hour, from: Date(timeIntervalSince1970: Double(hour) * 3600))
                var next = totals[totals.count - 1]
                next.values += CostSum(
                    onlyTotal ? bar.sum * (1 / Double(count)) : hours[hour], tariff,
                    isNight: tariff.night?.contains(clock) ?? false, standing: standing, feedIn: prices.feedInPerKWh ?? 0, oil: prices.oilPerLitre ?? 0,
                    // Nobody knows at what time a daily total was used.
                    isEstimate: tariff.isEstimate || (onlyTotal && tariff.night != nil)
                ).values
                totals.append(next)
            }
        }
        first = start
        self.totals = totals
    }

    /// Hours that are only partly inside count in proportion.
    public func sum(from start: Double, to end: Double) -> CostSum {
        var sum = CostSum()
        sum.values = total(at: max(start, end)) - total(at: start)
        return sum
    }

    private func total(at time: Double) -> SIMD32<Double> {
        let place = min(Double(totals.count - 1), max(0, time / 3600 - Double(first)))
        let index = Int(place), low = totals[index].values
        guard index + 1 < totals.count else { return low }
        return low + (totals[index + 1].values - low) * (place - Double(index))
    }
}
