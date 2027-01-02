import Foundation

/// Whether anyone was in the house on a day, from its electricity alone. Agrees with a closer look at the same days on 98 % of them from October to April.
/// It is only an estimate: quiet days at home can look like days away.
struct Presence: Equatable, Sendable {
    struct Hour {
        /// Mean watts, without the heating rod and the car.
        let houseW: Double
        let solarW: Double
        let carWh: Double
    }

    private static let window = 21, fewestDays = 14, fewestHours = 20, fewestDarkHours = 8
    private static let chargedWh = 1000.0, sunny = 3.0
    /// Multiples of what the house uses when little happens.
    private static let awayBelow = 1.7, homeFrom = 2.5

    /// Without the days on which it can't be told.
    private(set) var isHome: [LocalDay: Bool] = [:]
    /// The others for which there is some power.
    private(set) var unsure: Set<LocalDay> = []

    init(_ flows: FlowHistory) {
        // Daily totals say nothing about busy hours.
        let days = flows.days.filter { !flows.hasOnlyTotals(at: $0.start) }
        let hours = days.map { day in
            (Int(day.start / 3600)..<Int(day.end / 3600)).compactMap { hour -> Hour? in
                let sum = flows.hours[hour]
                guard sum.hours > 0 else { return nil }
                return Hour(houseW: max(0, sum.amounts.house - sum.car) / sum.hours, solarW: sum.amounts.solar / sum.hours, carWh: sum.car)
            }
        }
        for (index, answer) in Self.answers(hours).enumerated() {
            let day = days[index].day
            if let answer { isHome[day] = answer } else if !hours[index].isEmpty { unsure.insert(day) }
        }
    }

    /// Nil where it can't be told.
    static func answers(_ days: [[Hour]]) -> [Bool?] {
        let lows = days.map { $0.count >= fewestHours ? quantile($0.map(\.houseW), 0.3) : nil }
        return days.indices.map { index in
            let day = days[index]
            guard !day.isEmpty else { return nil }
            if day.reduce(0, { $0 + $1.carWh }) >= chargedWh { return true }
            let near = lows[max(0, index - window)...min(days.count - 1, index + window)].compactMap { $0 }
            guard near.count >= fewestDays, let quiet = quantile(near, 0.25), quiet > 0 else { return nil }
            // In strong sun, small errors in the heating rod's power look like use.
            let dark = day.filter { $0.solarW < sunny * quiet }.map(\.houseW).sorted()
            guard dark.count >= 3 else { return nil }
            let busy = dark.suffix(3).reduce(0) { $0 + max(0, $1 / quiet - 1) } / 3
            if busy >= homeFrom { return true }
            return busy < awayBelow && day.count >= fewestHours && dark.count >= fewestDarkHours ? false : nil
        }
    }

    private static func quantile(_ values: [Double], _ share: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted(), place = Double(sorted.count - 1) * share, low = Int(place)
        return sorted[low] + (sorted[min(low + 1, sorted.count - 1)] - sorted[low]) * (place - Double(low))
    }
}
