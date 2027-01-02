import Foundation

/// The values of the weather station, numbered as they are stored.
public enum WeatherMetric: Int, CaseIterable, Sendable {
    case wind, light, temperature, rain
    /// In millimetres an hour. The station only knows whether it rains.
    case rainfall

    /// The axis for values between these two. It never zooms in so far that noise looks like a change.
    public func scale(_ low: Double, _ high: Double) -> ClosedRange<Double> {
        switch self {
        case .wind: return 0...ChartScale.fitting(max(high, 4)).top
        case .light: return 0...ChartScale.fitting(max(high, 10)).top
        case .rainfall: return 0...ChartScale.fitting(max(high, 2)).top
        case .rain: return 0...1
        case .temperature:
            let step = Self.step(low, high), bottom = (low / step).rounded(.down) * step
            return bottom...max(bottom + 2 * step, (high / step).rounded(.up) * step)
        }
    }

    public func ticks(_ range: ClosedRange<Double>) -> [Double] {
        let (low, high) = (range.lowerBound, range.upperBound)
        return switch self {
        case .wind, .light, .rainfall: ChartScale.ticks(range, step: ChartScale.fitting(high).step)
        case .rain: [0, 1]
        case .temperature: ChartScale.ticks(range, step: Self.step(low, high))
        }
    }

    private static func step(_ low: Double, _ high: Double) -> Double { ChartScale.fitting(max(high - low, 4)).step }
}

extension AirLevels {
    public func points(_ metric: WeatherMetric, in viewport: Viewport) -> [AirPoint] { points(at: metric.rawValue, in: viewport) }

    /// Millimetres in each hour close up, and in each day or week from further away.
    public func rainfall(in viewport: Viewport) -> [(time: Double, length: Double, millimetres: Double)] {
        let length = Self.step(in: viewport), hours = max(1, length / 3600)
        return points(.rainfall, in: viewport).compactMap { point in point.mean.map { (point.time, length, $0 * hours) } }
    }
    public func totalRainfall(in viewport: Viewport) -> Double? { total(at: WeatherMetric.rainfall.rawValue, in: viewport) }
    /// For rain, the mean is the share of the time.
    public func summary(_ metric: WeatherMetric, in viewport: Viewport) -> Summary? { summary(at: metric.rawValue, in: viewport) { _ in false } }
}

/// The phone's own copy of the weather, because the hub forgets everything after about a year.
public actor WeatherHistory {
    private static let pause = 1800.0
    /// The hub keeps every minute of a week, with a little time to spare.
    private static let week = 6.5 * 86400

    private let file: URL
    private let now: @Sendable () -> Date
    private var series: AirSeries
    private var askedAt = Date.distantPast
    public private(set) var levels: AirLevels

    /// - Parameter seed: hourly values from before, for a phone that has none yet.
    public init(directory: URL, seed: () -> [WeatherSample], now: @escaping @Sendable () -> Date = { .now }) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appending(path: "quarters-1.bin")
        self.now = now
        if FileManager.default.fileExists(atPath: file.path) {
            // Overwriting one that can't be read would lose what the hub has forgotten.
            guard let saved = AirSeries(data: try Data(contentsOf: file)) else { throw DeviceError.unexpectedResponse }
            series = saved
        } else {
            series = AirSeries()
            series.mergeMissing(WeatherSample.hourly(seed()))
        }
        levels = AirLevels(series)
    }

    /// What is worth a backup. Nil before the hub's first answer, because that replaces the coarser values a build brings along.
    public var measured: AirSeries? { FileManager.default.fileExists(atPath: file.path) ? series : nil }

    /// Adds what the hub knows since the last time. Returns whether it was asked.
    public func update(from station: WeatherStation) async throws -> Bool {
        let time = now()
        guard time.timeIntervalSince(askedAt) >= Self.pause else { return false }
        askedAt = time
        let isLong = levels.end.map { time.timeIntervalSince1970 - $0 > Self.week } ?? true
        let samples = try await station.read(.week)
        // The first quarter is probably cut off.
        series.merge(Array(WeatherSample.quarters(samples).dropFirst()))
        if isLong, let year = try? await station.read(.year) { series.mergeMissing(WeatherSample.hourly(year)) }
        try series.data.write(to: file, options: .atomic)
        levels = AirLevels(series)
        return true
    }
}

/// What a build brings along about the weather station. Git ignores the file.
public struct WeatherSeed: Decodable, Sendable {
    private let key: [UInt8]
    private let eui: Int?
    private let hours: Hours?
    /// Where the archive should look.
    public let place: WeatherArchive.Place?

    private struct Hours: Decodable, Sendable {
        let times: [Double]
        let wind: [Double?]
        let light: [Double?]
        let temperature: [Double?]
        let rain: [Double?]
    }

    public var access: WeatherAccess? { eui.map { WeatherAccess(key: key, eui: $0) } }

    public var samples: [WeatherSample] {
        guard let hours, [hours.wind, hours.light, hours.temperature, hours.rain].allSatisfy({ $0.count == hours.times.count }) else { return [] }
        return hours.times.indices.map {
            WeatherSample(time: hours.times[$0], wind: hours.wind[$0], light: hours.light[$0], temperature: hours.temperature[$0], isRaining: hours.rain[$0].map { $0 > 0 })
        }
    }

    public static func bundled(in bundle: Bundle = .main) -> WeatherSeed? {
        bundle.url(forResource: "weather", withExtension: "json").flatMap { try? JSONDecoder().decode(WeatherSeed.self, from: Data(contentsOf: $0)) }
    }
}
