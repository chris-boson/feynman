import Foundation

/// What happened in a quarter of an hour. Shorter than an hour, because the burner needs only a few to heat the water.
public struct RodSample: Equatable, Sendable {
    public var wattHours: Double?
    public var waterC: Double?

    public init(wattHours: Double? = nil, waterC: Double? = nil) {
        self.wattHours = wattHours
        self.waterC = waterC
    }
}

/// What the rod said at one moment.
public struct RodReading: Equatable, Sendable {
    public var time: Double
    public var powerW: Double?
    public var waterC: Double?

    public init(time: Double, powerW: Double?, waterC: Double?) {
        self.time = time
        self.powerW = powerW
        self.waterC = waterC
    }

    // iOS refreshes a widget irregularly. Longer breaks stay gaps.
    private static let bridged = 4

    /// The mean of each quarter hour, and a straight line across short breaks.
    static func quarters(_ readings: [RodReading]) -> [Int: RodSample] {
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        var samples = Dictionary(grouping: readings) { Int(($0.time / RodSeries.length).rounded(.down)) }.mapValues { group in
            RodSample(wattHours: mean(group.compactMap(\.powerW)).map { $0 * RodSeries.length / 3600 }, waterC: mean(group.compactMap(\.waterC)))
        }
        let known = samples.keys.sorted()
        for (low, high) in zip(known, known.dropFirst()) where (2...bridged).contains(high - low) {
            guard let a = samples[low], let b = samples[high] else { continue }
            for slot in low + 1..<high {
                let share = Double(slot - low) / Double(high - low)
                func between(_ a: Double?, _ b: Double?) -> Double? { a.flatMap { a in b.map { a + ($0 - a) * share } } }
                samples[slot] = RodSample(wattHours: between(a.wattHours, b.wattHours), waterC: between(a.waterC, b.waterC))
            }
        }
        return samples
    }
}

extension SharedStore {
    private static let interval = 270.0
    // About six weeks of the widget's readings, in case the app stays closed that long.
    private static let kept = 4000
    /// The app and the widget each write their own list, so that neither overwrites the other's.
    static let writers = ["app", "widget"]
    private static let writer = Bundle.main.bundlePath.hasSuffix(".appex") ? "widget" : "app"

    /// The rod keeps no history itself that the app could read later.
    public func record(_ rod: HeatingRodState, at date: Date = .now) { record(rod, at: date, by: Self.writer) }

    func record(_ rod: HeatingRodState, at date: Date, by writer: String) {
        guard rod.powerW != nil || rod.waterTempC != nil else { return }
        var rows = rodRows(writer)
        let time = date.timeIntervalSince1970.rounded()
        if let last = rows.last?.first ?? nil, abs(time - last) < Self.interval { return }
        rows.append([time, rod.powerW, rod.waterTempC])
        saveRodRows(Array(rows.suffix(Self.kept)), writer)
    }

    public var rodReadings: [RodReading] {
        Self.writers.flatMap(rodRows).compactMap { row in
            guard row.count == 3, let time = row[0] else { return nil }
            return RodReading(time: time, powerW: row[1], waterC: row[2])
        }.sorted { $0.time < $1.time }
    }
}
