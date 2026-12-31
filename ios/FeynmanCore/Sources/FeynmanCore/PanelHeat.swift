import Foundation

/// An estimate of the heat from the solar hot water panels. Nothing measures it, but the solar power system on the same house shows how much sun there was.
public struct PanelHeat: Equatable, Sendable {
    /// Watt-hours into the tank, before its losses.
    public struct Estimate: Equatable, Sendable {
        public let low: Double
        public let middle: Double
        public let high: Double
    }

    private struct Sum: Equatable, Sendable {
        /// Low, middle, high.
        var heat = SIMD3<Double>()
        var days = 0.0
    }

    // From sunny days without the burner, July 2022 to 2026. A measured flow could narrow these three down.
    /// Heat for each unit of solar power, in the order low, middle, high.
    private static let factors = SIMD3<Double>(0.25, 0.4, 0.55)
    /// How much of it remains once the rod has heated the tank.
    private static let remaining = SIMD3<Double>(0, 0.35, 0.6)
    /// The rod's watt-hours a day from which on it takes heat away from the panels, and those that take the most.
    private static let rodFrom = 8000.0, rodTo = 20_000.0
    /// What usually remains from January to December, for days on which the rod wasn't measured.
    private static let typical: [SIMD3<Double>] = [
        SIMD3(1, 1, 1), SIMD3(0.94, 0.96, 0.97), SIMD3(0.72, 0.82, 0.89), SIMD3(0.52, 0.69, 0.81), SIMD3(0.73, 0.82, 0.89), SIMD3(0.90, 0.93, 0.96),
        SIMD3(0.96, 0.98, 0.99), SIMD3(0.91, 0.94, 0.96), SIMD3(0.76, 0.84, 0.90), SIMD3(0.94, 0.96, 0.98), SIMD3(1, 1, 1), SIMD3(1, 1, 1),
    ]
    /// So much solar power a day comes from light that is too weak to warm the water.
    private static let threshold = 3000.0
    /// The daily totals before the log lack the inverter's losses.
    private static let totalsShare = 0.976

    /// The beginning of every day, and of the one after the last.
    private var starts: [Double] = []
    /// Running totals of the heat, and of the days with values.
    private var sums = [Sum()]

    public init(_ flows: FlowHistory = FlowHistory(), rod: RodHistory = RodHistory()) {
        guard let last = flows.days.last else { return }
        let logStart = flows.totalsEnd ?? -.infinity
        for day in flows.days {
            var sum = sums[sums.count - 1]
            if day.sum.hours > 0 || day.sum.stacked > 0 {
                let solar = day.sum.amounts.solar / (day.start < logStart ? Self.totalsShare : 1)
                let possible = Self.factors * max(0, solar - Self.threshold)
                sum.heat += possible * Self.share(day, rod)
                sum.days += 1
            }
            starts.append(day.start)
            sums.append(sum)
        }
        starts.append(last.end)
    }

    /// Days that are only partly inside count in proportion. Nil where no solar power is known.
    public func estimate(from start: Double, to end: Double) -> Estimate? {
        let a = total(start), b = total(max(start, end))
        guard b.days > a.days else { return nil }
        let heat = b.heat - a.heat
        return Estimate(low: heat.x, middle: heat.y, high: heat.z)
    }

    /// The panels add less to a tank that the rod has already heated.
    private static func share(_ day: FlowBar, _ rod: RodHistory) -> SIMD3<Double> {
        // Nothing is known about the rod before its history.
        guard let first = rod.first, day.day >= first else { return SIMD3(repeating: 1) }
        guard let energy = rod.wholeDay(from: day.start, to: day.end) else {
            return typical[LocalDay.calendar.component(.month, from: Date(timeIntervalSince1970: day.start)) - 1]
        }
        let effect = min(1, max(0, (energy - rodFrom) / (rodTo - rodFrom)))
        let taken = (SIMD3(repeating: 1) - remaining) * effect
        return SIMD3(repeating: 1) - taken
    }

    private func total(_ time: Double) -> Sum {
        guard let first = starts.first, let last = starts.last, time > first else { return sums[0] }
        guard time < last else { return sums[sums.count - 1] }
        var low = 0, high = starts.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= time { low = middle } else { high = middle }
        }
        let share = (time - starts[low]) / (starts[high] - starts[low]), a = sums[low], b = sums[high]
        return Sum(heat: a.heat + (b.heat - a.heat) * share, days: a.days + (b.days - a.days) * share)
    }
}
