import Foundation

/// An estimate of the heat from the solar hot water panels. Nothing measures it, but the solar power system on the same house shows how much sun there was.
public struct PanelHeat: Equatable, Sendable {
    /// Watt-hours into the tank, before its losses.
    public struct Estimate: Equatable, Sendable {
        public let low: Double
        public let middle: Double
        public let high: Double
    }

    /// Heat for each unit of solar power, from the tank's warming on sunny days without the rod and the burner. A measured flow could narrow this down.
    private static let low = 0.25, middle = 0.5, high = 0.7
    /// So much solar power a day comes from light that is too weak to warm the water.
    private static let threshold = 3000.0
    /// The daily totals before the log lack the inverter's losses.
    private static let totalsShare = 0.976

    /// The beginning of every day, and of the one after the last.
    private var starts: [Double] = []
    /// Running totals of the solar power above the threshold, and of the days with values.
    private var sums: [(power: Double, days: Double)] = [(0, 0)]

    public init(_ flows: FlowHistory = FlowHistory()) {
        guard let last = flows.days.last else { return }
        let logStart = flows.totalsEnd ?? -.infinity
        for day in flows.days {
            var sum = sums[sums.count - 1]
            if day.sum.hours > 0 || day.sum.stacked > 0 {
                let solar = day.sum.amounts.solar / (day.start < logStart ? Self.totalsShare : 1)
                sum.power += max(0, solar - Self.threshold)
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
        let power = b.power - a.power
        return Estimate(low: power * Self.low, middle: power * Self.middle, high: power * Self.high)
    }

    private func total(_ time: Double) -> (power: Double, days: Double) {
        guard let first = starts.first, let last = starts.last, time > first else { return sums[0] }
        guard time < last else { return sums[sums.count - 1] }
        var low = 0, high = starts.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= time { low = middle } else { high = middle }
        }
        let share = (time - starts[low]) / (starts[high] - starts[low]), a = sums[low], b = sums[high]
        return (a.power + (b.power - a.power) * share, a.days + (b.days - a.days) * share)
    }

    public static func == (a: PanelHeat, b: PanelHeat) -> Bool { a.starts == b.starts && a.sums.elementsEqual(b.sums, by: ==) }
}
