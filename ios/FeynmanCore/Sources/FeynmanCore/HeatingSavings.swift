import Foundation

/// The oil that the heating's reduced mode saved while nobody was home. What the house usually needs at the same weather shows on the days with someone home.
public struct HeatingSavings: Equatable, Sendable {
    public struct Saved: Equatable, Sendable {
        public let litres: Double
        /// Wide enough for other ways to calculate it, and for some days that are wrongly taken as home or away.
        public let range: ClosedRange<Double>
        /// Those that count.
        public let daysAway: Int
        /// Days of the heating season on which nobody can tell. They don't count.
        public let daysUnsure: Int
    }

    /// One day, in order and without holes.
    struct Day {
        let day: LocalDay
        /// Nil where nobody can tell.
        let isHome: Bool?
        /// Without estimates for missing readings.
        let isMeasured: Bool
        let litres: Double
        let burnerHours: Double
        let outdoor: Double
        let solarKWh: Double

        var isHeating: Bool { day.month >= 10 || day.month <= 4 }
        var winter: LocalDay { HeatingYear.first(of: day) }
    }

    /// Fewer say too little about what is usual.
    private static let fewestDays = 14, fewestStays = 3
    /// So long a time without the burner is another mode, such as the boiler's standby.
    private static let offDays = 10, offShare = 0.7
    /// Nobody needs heating above this.
    private static let warmC = 20.0

    private struct Counted: Equatable, Sendable {
        let middle: Double
        let litres: Double
    }

    /// What each counted day saved. Single days can be negative, only the sum means something.
    private var days: [Counted] = []
    private var unsure: [Double] = []

    public init() {}

    public init(_ flows: FlowHistory, _ conditions: HeatConditions, oil: OilHistory, water: RodHistory) {
        let isHome = Presence(flows).isHome
        guard let first = isHome.keys.min(), let last = isHome.keys.max() else {
            self.init()
            return
        }
        var runs: [[Day]] = [[]]
        for weather in conditions.weather(from: first, to: last) {
            if let weather, let day = Self.day(weather, oil, water, isHome[weather.day]) {
                runs[runs.count - 1].append(day)
            } else if !runs[runs.count - 1].isEmpty {
                runs.append([])
            }
        }
        self.init(runs)
    }

    private static func day(_ weather: (day: LocalDay, outdoor: Double, solarKWh: Double), _ oil: OilHistory, _ water: RodHistory, _ isHome: Bool?) -> Day? {
        let start = weather.day.start, end = weather.day.adding(1).start
        guard water.coverage(from: start, to: end) >= 0.95, let used = oil.used(from: start, to: end) else { return nil }
        return Day(
            day: weather.day, isHome: isHome, isMeasured: water.readShare(from: start, to: end) >= 0.95, litres: used,
            burnerHours: water.burner(from: start, to: end).hours, outdoor: weather.outdoor, solarKWh: weather.solarKWh
        )
    }

    init(_ runs: [[Day]]) {
        var usual: [(SIMD2<Double>, Double)] = [], away: [(LocalDay, SIMD2<Double>, Double)] = [], stays = 0
        for days in runs {
            let inputs = days.indices.map { index in
                // The house is slow, so the day before counts as much.
                SIMD2(max(0, Self.warmC - (days[index].outdoor + days[max(0, index - 1)].outdoor) / 2), days[index].solarKWh)
            }
            var start = 0
            while start < days.count {
                var end = start
                while end < days.count, days[end].isHome == days[start].isHome { end += 1 }
                let heating = (start..<end).filter { days[$0].isHeating }
                if days[start].isHome == true {
                    // The first two days warm the house up, and on the last one somebody left.
                    let steady = heating.filter { $0 >= start + 2 && $0 < end - 1 && days[$0].isMeasured }
                    usual += steady.map { (inputs[$0], days[$0].litres) }
                    stays += steady.isEmpty ? 0 : 1
                } else if days[start].isHome == false {
                    for winter in Dictionary(grouping: heating, by: { days[$0].winter }).values {
                        let off = winter.filter { days[$0].burnerHours < 0.1 }
                        if winter.count >= Self.offDays, Double(off.count) > Self.offShare * Double(winter.count) { continue }
                        away += winter.map { (days[$0].day, inputs[$0], days[$0].litres) }
                    }
                }
                start = end
            }
        }
        guard usual.count >= Self.fewestDays, stays >= Self.fewestStays, let line = Self.line(usual) else { return }
        unsure = runs.joined().filter { $0.isHome == nil && $0.isHeating }.map { $0.day.start + 12 * 3600 }
        days = away.map { day, inputs, used in Counted(middle: day.start + 12 * 3600, litres: max(0, (line * inputs).sum()) - used) }
    }

    /// Litres for each degree and for each kWh of sun, by least squares.
    private static func line(_ points: [(SIMD2<Double>, Double)]) -> SIMD2<Double>? {
        var xx = 0.0, xy = 0.0, yy = 0.0, right = SIMD2<Double>()
        for (inputs, litres) in points {
            xx += inputs.x * inputs.x
            xy += inputs.x * inputs.y
            yy += inputs.y * inputs.y
            right += inputs * litres
        }
        let determinant = xx * yy - xy * xy
        guard determinant > 1e-6 else { return nil }
        return SIMD2(yy * right.x - xy * right.y, xx * right.y - xy * right.x) / determinant
    }

    /// Nil without a counted day.
    public func saved(from start: Double, to end: Double) -> Saved? {
        let days = days.filter { (start..<end).contains($0.middle) }
        guard !days.isEmpty else { return nil }
        let sum = days.reduce(0) { $0 + $1.litres }, isLong = end - start > 200 * 86_400
        let below = isLong ? 0.2 * abs(sum) : max(15, 0.35 * abs(sum)), above = isLong ? 0.25 * abs(sum) : below
        return Saved(litres: sum, range: max(0, sum - below)...max(0, sum + above), daysAway: days.count, daysUnsure: unsure.filter { (start..<end).contains($0) }.count)
    }
}
