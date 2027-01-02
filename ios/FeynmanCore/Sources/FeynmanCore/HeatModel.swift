import Accelerate
import Foundation

/// What heats the water, learned from four years of complete readings. It is for times at which readings are missing, and for the panels beside the rod.
/// On periods it hadn't seen, the oil was 6 to 8 % off with all readings and 11 to 14 % with gaps like the app's own, where the burner's rule alone missed most.
struct HeatModel: Decodable, Sendable {
    /// One value for each quarter hour, without holes.
    struct Inputs {
        /// NaN without a reading.
        var water: [Float] = []
        var rodKW: [Float] = []
        var solarKW: [Float] = []
        /// The sun's height in degrees.
        var sun: [Float] = []
        var outdoor: [Float] = []
        /// Smoothed over a day.
        var outdoorDay: [Float] = []
        /// The time at the house.
        var hour: [Float] = []
        var isWeekend: [Bool] = []
        /// The day's electricity in kWh, and its mean over three and seven days around it.
        var house: [SIMD3<Float>] = []
    }

    struct Chances: Equatable {
        var burner: Float
        /// That it makes the water warmer by 2 °C in an hour.
        var heatingUp: Float
        /// The rod's likely power, for quarter hours in which nobody measured it.
        var rodKW: Float
    }

    struct Matrix: Decodable, Sendable {
        let values: [Float]
        let columns: Int

        init(from decoder: Decoder) throws {
            let rows = try decoder.singleValueContainer().decode([[Float]].self)
            values = rows.flatMap { $0 }
            columns = rows.first?.count ?? 0
        }
    }

    struct Network: Decodable, Sendable {
        struct Layer: Decodable, Sendable {
            let distance: Int
            /// For what was before, now and after.
            let weights: [Matrix]
            let bias: [Float]
        }
        let `in`: Matrix
        let inBias: [Float]
        let layers: [Layer]
        let out: Matrix
        let outBias: [Float]
    }

    struct Panels: Decodable, Sendable {
        let withWater: [Double]
        let withoutWater: [Double]
        let likely: Double
    }

    struct Litres: Decodable, Sendable {
        let start: [Double]
        let doubt: Double
        let driftPerMonth: [Double]
        let relativeError: Double
        let readingError: Double
    }

    /// Many small decision trees whose answers add up.
    struct Trees: Decodable, Sendable {
        let start: Double
        let rate: Double
        /// Each node has the number of an input or -1 for an answer, the threshold or the answer, and the nodes for lower and higher values.
        let trees: [[[Double]]]

        func value(_ inputs: [Double]) -> Double {
            trees.reduce(start) { sum, tree in
                var node = tree[0]
                while node[0] >= 0 { node = tree[Int(inputs[Int(node[0])] <= node[1] ? node[2] : node[3])] }
                return sum + rate * node[1]
            }
        }
    }

    let network: Network
    let panels: Panels
    let litres: Litres
    /// The burner's hours on a day without readings, as a multiple of the usual day.
    let burnerDay: Trees
    /// The rod's energy on such a day, also as a multiple of the usual.
    let rodDay: Trees
    let shareHeatingUp: Double

    static let shared: HeatModel = {
        let file = Bundle.module.url(forResource: "heat-model", withExtension: "json")!
        return try! JSONDecoder().decode(HeatModel.self, from: Data(contentsOf: file))
    }()

    /// So many quarter hours on each side make a difference.
    static let reach = 63

    /// The burner's chances in some of the quarter hours.
    func chances(_ inputs: Inputs, in range: Range<Int>) -> [Chances] {
        guard !range.isEmpty else { return [] }
        let around = max(0, range.lowerBound - Self.reach)..<min(inputs.water.count, range.upperBound + Self.reach)
        let rows = around.count
        var state = Self.tanh(Self.sum([(Self.features(inputs, around), network.in, 0)], network.inBias, rows))
        for layer in network.layers {
            let change = Self.tanh(Self.sum(zip(layer.weights, [-layer.distance, 0, layer.distance]).map { (state, $0, $1) }, layer.bias, rows))
            state = vDSP.add(state, change)
        }
        let result = Self.sum([(state, network.out, 0)], network.outBias, rows), width = network.outBias.count
        func chance(_ value: Float) -> Float { 1 / (1 + exp(-value)) }
        return range.map { index in
            let row = (index - around.lowerBound) * width
            return Chances(burner: chance(result[row]), heatingUp: chance(result[row + 1]), rodKW: 3.2 * chance(result[row + 2]))
        }
    }

    private static func tanh(_ values: [Float]) -> [Float] { vForce.tanh(values) }

    /// Adds up matrix products, each of them from rows that lie some steps earlier or later.
    private static func sum(_ parts: [(values: [Float], matrix: Matrix, offset: Int)], _ bias: [Float], _ rows: Int) -> [Float] {
        let width = bias.count
        var result = (0..<rows).flatMap { _ in bias }
        for (values, matrix, offset) in parts where abs(offset) < rows {
            let inputs = values.count / rows, count = rows - abs(offset)
            var product = [Float](repeating: 0, count: count * width)
            values.withUnsafeBufferPointer { values in
                vDSP_mmul(values.baseAddress! + max(0, offset) * inputs, 1, matrix.values, 1, &product, 1, vDSP_Length(count), vDSP_Length(width), vDSP_Length(inputs))
            }
            let first = max(0, -offset) * width
            for index in product.indices { result[first + index] += product[index] }
        }
        return result
    }

    /// The network's inputs, row by row.
    private static func features(_ inputs: Inputs, _ range: Range<Int>) -> [Float] {
        let water = inputs.water
        // The nearest readings count, however far away they are.
        var before = [Int?](repeating: nil, count: range.count), after = before
        var last = water[..<range.lowerBound].lastIndex { !$0.isNaN }
        for index in range {
            if !water[index].isNaN { last = index }
            before[index - range.lowerBound] = last
        }
        var next = water[range.upperBound...].firstIndex { !$0.isNaN }
        for index in range.reversed() {
            if !water[index].isNaN { next = index }
            after[index - range.lowerBound] = next
        }
        func filled(_ index: Int) -> Float {
            let a = range.contains(index) ? before[index - range.lowerBound] : water[...index].lastIndex { !$0.isNaN }
            let b = range.contains(index) ? after[index - range.lowerBound] : water[index...].firstIndex { !$0.isNaN }
            guard let a else { return b.map { water[$0] } ?? 45 }
            guard let b, b > a else { return water[a] }
            return water[a] + (water[b] - water[a]) * Float(index - a) / Float(b - a)
        }
        let low = max(0, range.lowerBound - 4), high = min(water.count, range.upperBound + 4)
        let degrees = (low..<high).map(filled)
        func change(_ from: Int, _ to: Int) -> Float { from >= 0 && to < water.count ? degrees[to - low] - degrees[from - low] : 0 }
        func distance(_ index: Int, _ other: Int?) -> Float { other.map { min(2000, Float(abs(index - $0))) } ?? 2000 }

        var rows: [Float] = []
        rows.reserveCapacity(range.count * 24)
        for index in range {
            let isKnown = !water[index].isNaN, rod = isKnown ? inputs.rodKW[index] : 0
            let back = distance(index, before[index - range.lowerBound]), ahead = distance(index, after[index - range.lowerBound])
            let near = exp(-min(back, ahead) / 48), angle = inputs.hour[index] * .pi / 12, house = inputs.house[index]
            let past = change(index - 1, index), future = change(index, index + 1)
            func squeezed(_ value: Float) -> Float { Foundation.tanh(value) * near }
            // One by one, because the compiler gives up on a long list of sums.
            func add(_ value: Float) { rows.append(value) }
            add((degrees[index - low] - 45) / 15 * near)
            add(squeezed(past / 3))
            add(squeezed(future / 3))
            add(squeezed(past / 0.5))
            add(squeezed(future / 0.5))
            add(squeezed(change(index - 4, index) / 5))
            add(squeezed(change(index, index + 4) / 5))
            add(rod / 2)
            add(rod > 0.2 ? 1 : 0)
            add(inputs.solarKW[index] / 3)
            add(max(inputs.sun[index], -10) / 30)
            add((inputs.outdoorDay[index] - 8) / 8)
            add((inputs.outdoor[index] - 8) / 8)
            for turns: Float in [1, 2] {
                add(sin(turns * angle))
                add(cos(turns * angle))
            }
            add(inputs.isWeekend[index] ? 1 : 0)
            add(isKnown ? 1 : 0)
            add(log1p(back) / 4)
            add(log1p(ahead) / 4)
            for span in 0..<3 { add(log(house[span] + 2) - 2.5) }
        }
        return rows
    }

    /// The chance that the panels warm the tank, also while something else does.
    /// - Parameters:
    ///   - solarKW: the mean of this quarter hour and its neighbors.
    ///   - solarKWh: what the day has brought up to here.
    ///   - water: the last reading before this quarter hour, if it isn't older than six hours.
    func panelsChance(solarKW: Double, solarKWh: Double, sun: Double, outdoor: Double, water: Double?) -> Double {
        guard sun >= 0 else { return 0 }
        var inputs: [Double] = [1, solarKW.squareRoot(), solarKW, (outdoor - 10) / 10, log1p(solarKWh)]
        if let water { inputs += [(water - 45) / 20, (water - 45) / 20 * solarKW] }
        let sum = zip(inputs, water == nil ? panels.withoutWater : panels.withWater).reduce(0) { $0 + $1.0 * $1.1 }
        return 1 / (1 + exp(-sum))
    }
}
