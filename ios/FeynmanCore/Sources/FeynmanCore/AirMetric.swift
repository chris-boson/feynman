import Foundation

/// The values of an air monitor, numbered as they are stored.
public enum AirMetric: Int, CaseIterable, Sendable {
    case score, co2, temperature, humidity, voc, fineDust

    /// Awair's name for the sensor.
    var sensor: String? {
        switch self {
        case .score: nil
        case .co2: "co2"
        case .temperature: "temp"
        case .humidity: "humid"
        case .voc: "voc"
        case .fineDust: "pm25"
        }
    }

    public func value(in reading: AirReading) -> Double? {
        switch self {
        case .score: reading.score
        case .co2: reading.co2ppm
        case .temperature: reading.temperatureC
        case .humidity: reading.humidityPercent
        case .voc: reading.vocPpb
        case .fineDust: reading.fineDust
        }
    }

    public func rating(_ value: Double) -> AirRating {
        switch self {
        // Awair calls 80 and more good, and less than 60 poor.
        case .score: value >= 80 ? .good : value >= 60 ? .fair : .poor
        case .co2: .co2(value)
        case .temperature: .temperature(value)
        case .humidity: .humidity(value)
        case .voc: .voc(value)
        case .fineDust: .fineDust(value)
        }
    }

    /// Where the rating changes, and to what it changes away from the good values.
    public var limits: [(value: Double, rating: AirRating)] {
        switch self {
        case .score: [(80, .fair), (60, .poor)]
        case .co2: [(1000, .fair), (2000, .poor)]
        case .temperature: [(16, .poor), (19, .fair), (25, .fair), (28, .poor)]
        case .humidity: [(30, .poor), (40, .fair), (60, .fair), (70, .poor)]
        case .voc: [(220, .fair), (660, .poor)]
        case .fineDust: [(15, .fair), (37.5, .poor)]
        }
    }

    /// Chemicals range from a few dozen to tens of thousands, so their axis counts in powers of ten.
    private var isLogarithmic: Bool { self == .voc }

    /// Where a value belongs on the axis.
    public func position(_ value: Double) -> Double { isLogarithmic ? log10(max(value, 10)) : value }

    /// The axis for values between these two. It never zooms in so far that noise looks like a change.
    public func scale(_ low: Double, _ high: Double) -> ClosedRange<Double> {
        switch self {
        case .score: return 0...100
        case .fineDust: return 0...ChartScale.fitting(max(high, 20)).top
        case .voc:
            let bottom = Self.steps([1, 2, 5]).last { $0 <= low } ?? 10
            let top = Self.steps([1, 2, 5]).first { $0 >= max(high, bottom * 10) } ?? high
            return position(bottom)...position(top)
        case .co2, .temperature, .humidity:
            let step = evenStep(low, high), bottom = (low / step).rounded(.down) * step
            return bottom...max(bottom + 2 * step, (high / step).rounded(.up) * step)
        }
    }

    /// Round values for the axis between these two positions.
    public func ticks(_ range: ClosedRange<Double>) -> [Double] {
        if isLogarithmic {
            // As many as fit into a low chart.
            let choices = [[1.0, 2, 5], [1, 3], [1]].map { digits in
                Self.steps(digits).filter { (range.lowerBound - 0.01...range.upperBound + 0.01).contains(position($0)) }
            }
            return choices.first { $0.count <= 6 } ?? choices[2]
        }
        return ChartScale.ticks(range, step: self == .score ? 25 : self == .fineDust ? ChartScale.fitting(range.upperBound).step : evenStep(range.lowerBound, range.upperBound))
    }

    private func evenStep(_ low: Double, _ high: Double) -> Double {
        ChartScale.fitting(max(high - low, self == .co2 ? 400 : self == .humidity ? 20 : 4)).step
    }

    /// The given digits in each power of ten, from 10 to 900,000.
    private static func steps(_ digits: [Double]) -> [Double] {
        [10.0, 100, 1000, 10_000, 100_000].flatMap { power in digits.map { $0 * power } }
    }
}
