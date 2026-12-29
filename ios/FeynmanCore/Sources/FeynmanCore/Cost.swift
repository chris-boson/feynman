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

    public init(tariffs: [Tariff] = [], feedInPerKWh: Double? = nil) {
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
    fileprivate var values = SIMD16<Double>()

    public init() {}

    fileprivate init(_ flow: FlowSum, _ tariff: Tariff, isNight: Bool, standing: Double, feedIn: Double, isEstimate: Bool) {
        let amounts = flow.amounts, price = isNight ? tariff.night?.perKWh ?? tariff.perKWh : tariff.perKWh
        values[isNight ? 1 : 0] = amounts.bought
        values[isNight ? 3 : 2] = amounts.bought / 1000 * price
        values[4] = standing
        values[5] = amounts.house / 1000 * price
        values[6] = amounts.fedIn / 1000 * feedIn
        values[7] = isEstimate ? 1 : 0
        values[8] = flow.car
        // What came from the roof could have been fed in instead.
        values[9] = (flow.carFromGrid * price + (flow.carFromSolar + flow.carFromBattery) * feedIn) / 1000
    }

    public var normalWattHours: Double { values[0] }
    public var nightWattHours: Double { values[1] }
    public var normal: Double { values[2] }
    public var night: Double { values[3] }
    public var standing: Double { values[4] }
    public var fedIn: Double { values[6] }
    public var paid: Double { normal + night + standing }
    /// Had the house bought everything at the moment when it used it.
    public var withoutSolar: Double { values[5] + standing }
    public var saved: Double { withoutSolar - paid + fedIn }
    /// Estimated, see `CarCharging`.
    public var carWattHours: Double { values[8] }
    public var car: Double { values[9] }
    /// At least a part of it.
    public var isEstimate: Bool { values[7] > 0 }
    /// A house always uses something.
    public var hasValues: Bool { values[5] > 0 }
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
                    isNight: tariff.night?.contains(clock) ?? false, standing: standing, feedIn: prices.feedInPerKWh ?? 0,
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

    private func total(at time: Double) -> SIMD16<Double> {
        let place = min(Double(totals.count - 1), max(0, time / 3600 - Double(first)))
        let index = Int(place), low = totals[index].values
        guard index + 1 < totals.count else { return low }
        return low + (totals[index + 1].values - low) * (place - Double(index))
    }
}
