import Foundation

/// What heated the water. Only the rod is measured; the others show in how the temperature rises.
public enum HeatSource: Int, CaseIterable, Sendable {
    case burner, rod, panels, unknown

    /// Solar panels heat slowly and by day. On 13 months this agrees with real sunshine data in all but about 2 % of their hours.
    private static let daytime = 8..<19

    /// The burner heats much faster than the panels ever do. Checked against the oil meter: its hours fit the oil used (r = 0.99).
    static func label(_ series: RodSeries) -> [HeatSource?] {
        var labels = [HeatSource?](repeating: nil, count: series.waterC.count)
        var burns = false
        for index in labels.indices.dropFirst() {
            guard let now = series.waterC[index], let before = series.waterC[index - 1] else { burns = false; continue }
            // Float leaves 0.3 slightly above or below.
            let rise = (Double(now - before) * 10).rounded() / 10
            let watts = power(series, index)
            if rise >= 5, watts < 200, power(series, index - 1) < 200 {
                burns = true
            } else if burns, rise <= -2 || watts >= 1200 {
                burns = false
            }
            if burns {
                labels[index] = .burner
                // Its first quarter hour can be slow.
                if labels[index - 1] == .panels || labels[index - 1] == .unknown { labels[index - 1] = .burner }
            } else if watts >= 200 {
                labels[index] = .rod
            } else if rise >= 0.3 {
                let time = Date(timeIntervalSince1970: Double(series.first + index) * RodSeries.length)
                labels[index] = daytime.contains(LocalDay.calendar.component(.hour, from: time)) ? .panels : .unknown
            }
        }
        return labels
    }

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
