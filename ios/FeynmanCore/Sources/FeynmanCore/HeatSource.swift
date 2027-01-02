import Foundation

/// What heated the water. Only the rod is measured; the others show in how the temperature rises.
public enum HeatSource: Int, CaseIterable, Sendable {
    case burner, rod, panels, unknown
    /// The rod is measured, the panels beside it are only likely.
    case rodAndPanels

    /// For up to two days after the burner, a hot tank goes on getting slowly warmer, in the dark too.
    private static let hotC = 55.0, burnerLasts = 192

    // While the boiler keeps the tank hot, the water hardly gets warmer. By itself it would cool by more than a degree an hour.
    /// Below this, the boiler has stopped.
    private static let coldC = 50.0
    /// A dip counts as held if the warmth is back within so many quarter hours.
    private static let dipLasts = 8, slackC = 0.5
    /// So many quarter hours without a reading can be filled.
    private static let longestGap = 32

    /// The burner heats much faster than the panels ever do, and afterwards the boiler holds the tank's temperature.
    /// Checked against 83 stretches between oil readings, July 2022 to 2026: r = 0.96, and nothing in the summers without oil.
    static func label(_ series: RodSeries, _ sun: Sunshine) -> [HeatSource?] {
        var labels = [HeatSource?](repeating: nil, count: series.waterC.count)
        var burns = false, holds = false
        var lastBurnt: Int?, last: Int?
        for index in labels.indices {
            guard let now = series.waterC[index] else { burns = false; continue }
            defer { last = index }
            guard let last, let before = series.waterC[last] else { continue }
            let watts = power(series, index)
            if index - last > 1 {
                let gap = fill(series, from: last, to: index, holds, sun)
                holds = gap.holds
                for filled in gap.slots { labels[filled] = .burner }
                if holds { labels[index] = .burner }
                if let end = gap.slots.last { lastBurnt = holds ? index : end }
                continue
            }
            // Float leaves 0.3 slightly above or below.
            let rise = (Double(now - before) * 10).rounded() / 10
            if rise >= 5, watts < 200, power(series, index - 1) < 200 {
                burns = true
                holds = true
            } else if burns, rise <= -2 || watts >= 1200 {
                burns = false
            }
            if !burns, watts >= 1200 || Double(now) < coldC { holds = false }
            if burns || holds && watts < 200 && isHeld(series, index, rise) {
                labels[index] = .burner
                lastBurnt = index
                // Its first quarter hour can be slow.
                if labels[index - 1] == .panels || labels[index - 1] == .unknown { labels[index - 1] = .burner }
            } else if watts >= 200 {
                labels[index] = sun.probablyWarmsThePanels(time(series, index)) ? .rodAndPanels : .rod
            } else if rise >= 0.3 {
                let isAfterBurner = Double(before) >= hotC && lastBurnt.map { index - $0 <= burnerLasts } ?? false
                labels[index] = !isAfterBurner && sun.reached(time(series, index)) ? .panels : .unknown
            }
        }
        addPanels(to: &labels, series, sun)
        return labels
    }

    /// If the panels warmed the water by themselves that day, they probably did beside the rod too, unless the sun was lower then.
    /// Right after the rod, the water went on warming on 75 % of such days, and on 36 % of the others.
    private static func addPanels(to labels: inout [HeatSource?], _ series: RodSeries, _ sun: Sunshine) {
        func day(_ index: Int) -> Int { Int(time(series, index) / 86_400) }
        var lowest: [Int: Double] = [:]
        for index in labels.indices.dropFirst() where labels[index] == .panels && labels[index - 1] == .panels {
            lowest[day(index)] = min(lowest[day(index)] ?? 90, Sunshine.height(at: time(series, index)))
        }
        for index in labels.indices where labels[index] == .rod {
            guard let needed = lowest[day(index)], sun.reached(time(series, index)), Sunshine.height(at: time(series, index)) >= needed else { continue }
            labels[index] = .rodAndPanels
        }
    }

    private static func isHeld(_ series: RodSeries, _ index: Int, _ rise: Double) -> Bool {
        let later = series.waterC[(index + 1)..<min(series.waterC.count, index + 1 + dipLasts)].compactMap { $0 }
        guard let warmest = later.max(), let now = series.waterC[index] else { return rise >= -slackC }
        return Double(warmest - now) >= -slackC - 0.01
    }

    /// What the boiler probably did between two readings that lie further apart, as the app's own often do.
    private static func fill(_ series: RodSeries, from last: Int, to index: Int, _ holds: Bool, _ sun: Sunshine) -> (slots: Range<Int>, holds: Bool) {
        let none = index..<index, missing = index - last - 1
        guard missing <= longestGap, power(series, last) < 200, power(series, index) < 200,
              let a = series.waterC[last].map(Double.init), let b = series.waterC[index].map(Double.init) else { return (none, false) }
        if holds, min(a, b) >= hotC, b >= a - 2 { return (last + 1..<index, true) }
        // It started or stopped at some moment in between, so about half of the time counts.
        if b >= coldC, b - a >= 10, !sun.reached(time(series, index)) { return (index - (missing + 1) / 2..<index, true) }
        if holds, a >= hotC { return (last + 1..<last + 1 + missing / 2, false) }
        return (none, false)
    }

    private static func time(_ series: RodSeries, _ index: Int) -> Double { (Double(series.first + index) + 0.5) * RodSeries.length }

    private static func power(_ series: RodSeries, _ index: Int) -> Double { Double(series.wattHours[index] ?? 0) * 3600 / RodSeries.length }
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
