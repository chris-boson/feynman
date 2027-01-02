import Foundation

/// How many litres the burner's hours need. That changes with the use of the house, so each pair of readings moves it, more so for much oil (a Kalman filter).
/// Predicting each of the last 63 stretches from those before it, this was off by 8 %, and litres for each hour alone by 11 %.
struct BurnerRate {
    /// For each hour, for each hour by how cold it was, and for each hour that heated the water up.
    private(set) var weights = HeatModel.shared.litres.start
    private var doubt: [[Double]]

    /// What happened between two readings.
    struct Period {
        let days: Double
        let litres: Double
        /// Nil where the burner's time is only estimated.
        let burner: RodHistory.BurnerTime?
    }

    /// - Parameter points: the meter at some moments.
    init(_ points: [(time: Double, meter: Double)], _ water: RodHistory) {
        self.init(zip(points, points.dropFirst()).map { a, b in
            Period(
                days: (b.time - a.time) / 86_400, litres: b.meter - a.meter,
                burner: water.readShare(from: a.time, to: b.time) >= 0.95 ? water.burner(from: a.time, to: b.time) : nil
            )
        })
    }

    init(_ periods: [Period]) {
        let model = HeatModel.shared.litres
        doubt = (0..<3).map { row in (0..<3).map { $0 == row ? model.doubt : 0 } }
        for period in periods {
            if let burner = period.burner { learn(burner, litres: period.litres, model) }
            for index in 0..<3 { doubt[index][index] += model.driftPerMonth[index] * period.days / 30 }
        }
    }

    func litres(_ time: RodHistory.BurnerTime) -> Double { max(0, sum(weights, Self.inputs(time))) }

    private mutating func learn(_ time: RodHistory.BurnerTime, litres: Double, _ model: HeatModel.Litres) {
        guard time.hours > 0 else { return }
        let inputs = Self.inputs(time), spread = doubt.map { sum($0, inputs) }
        // Nobody knows the time of day of a reading, which is worth about five litres.
        let error = pow(model.relativeError * max(litres, 10), 2) + pow(model.readingError, 2)
        let gain = spread.map { $0 / (sum(inputs, spread) + error) }, missed = litres - sum(weights, inputs)
        for row in 0..<3 {
            weights[row] += gain[row] * missed
            for column in 0..<3 { doubt[row][column] -= gain[row] * spread[column] }
        }
    }

    private static func inputs(_ time: RodHistory.BurnerTime) -> [Double] { [time.hours, time.cold, time.heatingUp] }

    private func sum(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } }
}
