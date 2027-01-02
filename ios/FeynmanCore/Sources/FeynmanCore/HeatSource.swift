import Foundation

/// What heated the water. Only the rod is measured; the others show in how the temperature rises.
public enum HeatSource: Int, CaseIterable, Sendable {
    case burner, rod, panels, unknown
    /// The rod is measured, the panels beside it are only likely.
    case rodAndPanels
}

/// What heated the water in each quarter hour of a series.
struct HeatLabels {
    /// For up to two days after the burner, a hot tank goes on getting slowly warmer, in the dark too.
    private static let hotC = 55.0, burnerLasts = 192

    // While the boiler keeps the tank hot, the water hardly gets warmer. By itself it would cool by more than a degree an hour.
    /// Below this, the boiler has stopped.
    private static let coldC = 50.0
    /// A dip counts as held if the warmth is back within so many quarter hours.
    private static let dipLasts = 8, slackC = 0.5
    /// A missing reading makes the burner's rule unsafe for so many quarter hours before and after it.
    private static let unsafeQuarters = 12
    /// Smaller chances only add up to hours that never were.
    private static let leastChance: Float = 0.05
    private static let leastRodKW: Float = 0.05
    /// So many days with readings are needed to know what is usual.
    private static let fewestDays = 30

    /// Only for quarter hours with a reading.
    private(set) var sources: [HeatSource?]
    /// How much of each quarter hour the burner heated, from 0 to 1. Nil where nothing is known.
    private(set) var burner: [Float?]
    /// The part of it that made the water clearly warmer.
    private(set) var heatingUp: [Float]
    /// What the rod probably used in quarter hours without its own value. Nil where it was measured or nothing is known.
    private(set) var rodWh: [Float?]
    /// How cold it was, from 0 at 18 °C to 1 at 3 °C. A litre then lasts less long.
    let cold: [Float]
    /// The sun is high enough to warm the panels.
    let sunny: [Bool]
    /// Days with hardly any reading.
    private(set) var emptyDays: [Range<Int>] = []

    private let series: RodSeries
    private let sun: Sunshine
    private let quarters: HeatConditions.Quarters
    /// Loaded only when there is something to label.
    private var model: HeatModel { .shared }

    init(_ series: RodSeries, _ conditions: HeatConditions) {
        let count = series.waterC.count
        self.series = series
        sun = conditions.sun
        quarters = conditions.quarters(series)
        sunny = quarters.inputs.sun.map { $0 >= 10 }
        cold = quarters.outdoorSlow.map { max(0, 18 - $0) / 15 }
        sources = Array(repeating: nil, count: count)
        burner = Array(repeating: 0, count: count)
        heatingUp = Array(repeating: 0, count: count)
        rodWh = Array(repeating: nil, count: count)
        var missing = [0]
        missing.reserveCapacity(count + 1)
        for value in series.waterC { missing.append(missing[missing.count - 1] + (value == nil ? 1 : 0)) }
        let isUnsafe = (0..<count).map { missing[min(count, $0 + Self.unsafeQuarters + 1)] - missing[max(0, $0 - Self.unsafeQuarters)] > 0 }
        func missingShare(_ day: Range<Int>) -> Double { Double(missing[day.upperBound] - missing[day.lowerBound]) / Double(day.count) }
        emptyDays = quarters.days.map(\.slots).filter { missingShare($0) > 0.95 }

        fillGaps(isUnsafe)
        followRules(isUnsafe)
        fillEmptyDays(usual: quarters.days.filter { missingShare($0.slots) <= 0.06 })
    }

    /// The learned model takes over where readings are missing.
    private mutating func fillGaps(_ isUnsafe: [Bool]) {
        var isAsked = isUnsafe
        for day in emptyDays { for slot in day { isAsked[slot] = false } }
        var slot = 0
        while slot < isAsked.count {
            guard isAsked[slot] else { slot += 1; continue }
            let start = slot
            while slot < isAsked.count, isAsked[slot] { slot += 1 }
            for (slot, chances) in zip(start..<slot, model.chances(quarters.inputs, in: start..<slot)) {
                burner[slot] = chances.burner >= Self.leastChance ? chances.burner : 0
                heatingUp[slot] = chances.heatingUp >= Self.leastChance ? chances.heatingUp : 0
                if series.wattHours[slot] == nil { rodWh[slot] = chances.rodKW >= Self.leastRodKW ? chances.rodKW * 250 : 0 }
            }
        }
    }

    /// The burner heats much faster than the panels ever do, and afterwards the boiler holds the tank's temperature.
    /// Checked against 83 stretches between oil readings, July 2022 to 2026: r = 0.96, and nothing in the summers without oil.
    private mutating func followRules(_ isUnsafe: [Bool]) {
        let water = series.waterC
        var burns = false, holds = false
        var lastBurnt: Int?
        for index in water.indices {
            let isLikelyBurner = isUnsafe[index] && burner[index]! >= 0.5
            if isLikelyBurner { lastBurnt = index }
            guard let now = water[index] else { burns = false; holds = false; continue }
            let before = index > 0 ? water[index - 1] : nil
            let watts = power(index)
            // Float leaves 0.3 slightly above or below.
            let rise = before.map { (Double(now - $0) * 10).rounded() / 10 }
            if isUnsafe[index] {
                burns = false
                holds = isLikelyBurner && Double(now) >= Self.coldC
            } else if let rise {
                if rise >= 5, watts < 200, power(index - 1) < 200 {
                    burns = true
                    holds = true
                } else if burns, rise <= -2 || watts >= 1200 {
                    burns = false
                }
                if !burns, watts >= 1200 || Double(now) < Self.coldC { holds = false }
                if burns || holds && watts < 200 && isHeld(index, rise) {
                    setBurner(index)
                    lastBurnt = index
                    // Its first quarter hour can be slow.
                    if !isUnsafe[index - 1], sources[index - 1] == .panels || sources[index - 1] == .unknown { setBurner(index - 1) }
                }
            }
            if isLikelyBurner {
                sources[index] = .burner
            } else if sources[index] != .burner {
                sources[index] = otherSource(index, watts, rise, before, lastBurnt)
            }
        }
    }

    private mutating func setBurner(_ index: Int) {
        sources[index] = .burner
        burner[index] = 1
        if index >= 4, let now = series.waterC[index], let hourAgo = series.waterC[index - 4], now - hourAgo > 2 { heatingUp[index] = 1 }
    }

    private func otherSource(_ index: Int, _ watts: Double, _ rise: Double?, _ before: Float?, _ lastBurnt: Int?) -> HeatSource? {
        // The rod hides what the panels do: it warms the water at the sensor anywhere between hardly and 20 °C per kWh.
        if watts >= 200 { return panelsChance(index) >= model.panels.likely ? .rodAndPanels : .rod }
        guard let rise, let before, rise >= 0.3 else { return nil }
        let isAfterBurner = Double(before) >= Self.hotC && lastBurnt.map { index - $0 <= Self.burnerLasts } ?? false
        return !isAfterBurner && sun.reached((Double(series.first + index) + 0.5) * RodSeries.length) ? .panels : .unknown
    }

    private func panelsChance(_ index: Int) -> Double {
        let inputs = quarters.inputs, neighbors = max(0, index - 1)...min(inputs.solarKW.count - 1, index + 1)
        let last = (max(0, index - 24)..<index).last { series.waterC[$0] != nil }
        return model.panelsChance(
            solarKW: Double(inputs.solarKW[neighbors].reduce(0, +)) / Double(neighbors.count), solarKWh: Double(quarters.solarSoFar[index]), sun: Double(inputs.sun[index]),
            outdoor: Double(inputs.outdoor[index]), water: last.flatMap { series.waterC[$0] }.map(Double.init)
        )
    }

    private func isHeld(_ index: Int, _ rise: Double) -> Bool {
        let later = series.waterC[(index + 1)..<min(series.waterC.count, index + 1 + Self.dipLasts)].compactMap { $0 }
        guard let warmest = later.max(), let now = series.waterC[index] else { return rise >= -Self.slackC }
        return Double(warmest - now) >= -Self.slackC - 0.01
    }

    /// From the weather and the house's electricity. The model only knows how a day compares with a usual one, so other days show what is usual.
    private mutating func fillEmptyDays(usual days: [HeatConditions.Quarters.Day]) {
        guard !emptyDays.isEmpty, days.count >= Self.fewestDays else { return fill(nil, nil) }
        func usual(_ trees: HeatModel.Trees, _ inputs: @escaping (HeatConditions.Quarters.Day) -> [Double]?, _ seen: (Range<Int>) -> Float) -> ((HeatConditions.Quarters.Day) -> Double?)? {
            var sum = 0.0, expected = 0.0
            for day in days {
                guard let values = inputs(day) else { continue }
                expected += max(0, trees.value(values))
                sum += Double(seen(day.slots))
            }
            guard expected > 0 else { return nil }
            return { day in inputs(day).map { max(0, trees.value($0)) * sum / expected } }
        }
        let burner = burner, wattHours = series.wattHours
        fill(
            usual(model.burnerDay, \.burnerInputs) { slots in burner[slots].reduce(0) { $0 + ($1 ?? 0) } / 4 },
            usual(model.rodDay, \.rodInputs) { slots in wattHours[slots].reduce(0) { $0 + ($1 ?? 0) } }
        )
    }

    private mutating func fill(_ burnerHours: ((HeatConditions.Quarters.Day) -> Double?)?, _ rodEnergy: ((HeatConditions.Quarters.Day) -> Double?)?) {
        let empty = Set(emptyDays)
        for day in quarters.days where empty.contains(day.slots) {
            // A day at the edge isn't whole.
            let share = burnerHours?(day).map { Float(min(1, $0 / 24)) }, energy = rodEnergy?(day).map { Float(min($0, day.houseKWh * 1000) * Double(day.slots.count) / 96) }
            // The rod follows the sun.
            let sun = quarters.inputs.solarKW[day.slots].reduce(0, +)
            for slot in day.slots {
                burner[slot] = share
                heatingUp[slot] = (share ?? 0) * Float(model.shareHeatingUp)
                if series.wattHours[slot] == nil, let energy { rodWh[slot] = sun > 0 ? energy * quarters.inputs.solarKW[slot] / sun : energy / Float(day.slots.count) }
            }
        }
    }

    private func power(_ index: Int) -> Double { Double(series.wattHours[index] ?? 0) * 3600 / RodSeries.length }
}

/// Values that were read before the app could. Git ignores the file.
public struct WaterSeed: Decodable {
    let first: Int
    let water: [Double?]
    let wattHours: [Double?]

    public static func load(_ url: URL) -> [Int: RodSample] {
        guard let data = try? Data(contentsOf: url), let seed = try? JSONDecoder().decode(WaterSeed.self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(seed.water, seed.wattHours).enumerated().compactMap { index, values in
            let sample = RodSample(wattHours: values.1, waterC: values.0)
            return sample == RodSample() ? nil : (seed.first + index, sample)
        })
    }
}
