import Foundation

/// Every quarter of an hour of the past air values, without gaps in the numbering. A year takes about a megabyte.
public struct AirSeries: Equatable, Sendable {
    public static let step = 900
    private(set) var first = 0
    private(set) var slots: [SIMD8<Float>] = []

    public init() {}

    /// Fills gaps only.
    mutating func mergeMissing(_ samples: [AirSample]) {
        let end = first + slots.count
        merge(samples.filter {
            let slot = Int(($0.time / Double(Self.step)).rounded(.down))
            guard slot >= first, slot < end else { return true }
            let values = slots[slot - first]
            return !any(values .== values)
        })
    }

    mutating func merge(_ samples: [AirSample]) {
        let numbered = samples.map { (Int(($0.time / Double(Self.step)).rounded(.down)), $0.values) }
        guard let low = numbered.map(\.0).min(), let high = numbered.map(\.0).max() else { return }
        if slots.isEmpty { first = low }
        if low < first {
            slots.insert(contentsOf: repeatElement(AirSample.noValues, count: first - low), at: 0)
            first = low
        }
        let missing = high - (first + slots.count) + 1
        if missing > 0 { slots.append(contentsOf: repeatElement(AirSample.noValues, count: missing)) }
        for (slot, values) in numbered { slots[slot - first] = values }
    }

    // A plain copy of memory, because the file never leaves this phone.
    var data: Data {
        var data = withUnsafeBytes(of: Int64(first)) { Data($0) }
        slots.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    init?(data: Data) {
        let size = MemoryLayout<SIMD8<Float>>.stride
        guard data.count >= 8, (data.count - 8) % size == 0 else { return nil }
        first = Int(data.withUnsafeBytes { $0.loadUnaligned(as: Int64.self) })
        slots = Array(repeating: SIMD8(), count: (data.count - 8) / size)
        _ = slots.withUnsafeMutableBytes { data.copyBytes(to: $0, from: 8..<data.count) }
    }
}

/// The mean and range of one value around one moment. Without a mean where nothing was measured.
public struct AirPoint: Equatable, Sendable {
    public let time: Double
    public let mean: Double?
    public let low: Double
    public let high: Double
}

/// The past air values in the levels of detail that the timeline draws.
public struct AirLevels: Sendable {
    public struct Summary: Equatable, Sendable {
        public let mean: Double
        public let low: Double
        public let high: Double
        /// The share of the time, from 0 to 1.
        public let goodShare: Double
    }

    private struct Block {
        let start: Double
        let end: Double
        var sum = SIMD8<Float>()
        var count = SIMD8<Float>()
        var low = SIMD8<Float>(repeating: .infinity)
        var high = SIMD8<Float>(repeating: -.infinity)

        mutating func add(_ values: SIMD8<Float>) {
            let known = values .== values
            sum.replace(with: sum + values, where: known)
            count.replace(with: count + 1, where: known)
            low.replace(with: values, where: known .& (values .< low))
            high.replace(with: values, where: known .& (values .> high))
        }

        mutating func add(_ other: Block) {
            sum += other.sum
            count += other.count
            low.replace(with: other.low, where: other.low .< low)
            high.replace(with: other.high, where: other.high .> high)
        }

        func point(_ metric: Int) -> AirPoint {
            let mean = count[metric] > 0 ? Double(sum[metric] / count[metric]) : nil
            return AirPoint(time: (start + end) / 2, mean: mean, low: Double(low[metric]), high: Double(high[metric]))
        }
    }

    private let quarters: AirSeries
    private let hours: [Block]
    private let days: [Block]
    private let weeks: [Block]

    /// Seconds since 1970; nil without any values.
    public var first: Double? { quarters.slots.isEmpty ? nil : Double(quarters.first * AirSeries.step) }
    public var end: Double? { first.map { $0 + Double(quarters.slots.count * AirSeries.step) } }

    public init(_ series: AirSeries = AirSeries()) {
        quarters = series
        var hours: [Block] = []
        for (index, values) in series.slots.enumerated() {
            let hour = Double((series.first + index) / 4) * 3600
            if hours.last?.start != hour { hours.append(Block(start: hour, end: hour + 3600)) }
            hours[hours.count - 1].add(values)
        }
        self.hours = hours
        days = Self.group(hours, by: .day)
        weeks = Self.group(days, by: .weekOfYear)
    }

    private static func group(_ parts: [Block], by unit: Calendar.Component) -> [Block] {
        var blocks: [Block] = []
        for part in parts {
            if blocks.last.map({ part.start >= $0.end }) ?? true {
                let interval = LocalDay.calendar.dateInterval(of: unit, for: Date(timeIntervalSince1970: part.start))!
                blocks.append(Block(start: interval.start.timeIntervalSince1970, end: interval.end.timeIntervalSince1970))
            }
            blocks[blocks.count - 1].add(part)
        }
        return blocks
    }

    /// The curve inside the viewport and one step beyond each edge.
    public func points(_ metric: AirMetric, in viewport: Viewport) -> [AirPoint] { points(at: metric.rawValue, in: viewport) }

    /// How many seconds each point stands for.
    public static func step(in viewport: Viewport) -> Double {
        switch viewport.span / 86400 {
        case ...4: Double(AirSeries.step)
        case ...16: 3600
        case ...400: 86400
        default: 7 * 86400
        }
    }

    func points(at metric: Int, in viewport: Viewport) -> [AirPoint] { points(at: metric, in: viewport, every: Self.step(in: viewport)) }

    private func points(at metric: Int, in viewport: Viewport, every step: Double) -> [AirPoint] {
        switch step {
        case Double(AirSeries.step):
            let low = max(quarters.first, Int((viewport.start / step).rounded(.down)) - 1)
            let high = min(quarters.first + quarters.slots.count, Int((viewport.end / step).rounded(.up)) + 1)
            guard low < high else { return [] }
            return (low..<high).map { slot in
                let value = Double(quarters.slots[slot - quarters.first][metric])
                return AirPoint(time: (Double(slot) + 0.5) * step, mean: value.isNaN ? nil : value, low: value, high: value)
            }
        case 3600: return Self.visible(hours, viewport, metric, margin: step)
        case 86400: return Self.visible(days, viewport, metric, margin: step)
        default: return Self.visible(weeks, viewport, metric, margin: step)
        }
    }

    private static func visible(_ blocks: [Block], _ viewport: Viewport, _ metric: Int, margin: Double) -> [AirPoint] {
        blocks.filter { $0.end > viewport.start - margin && $0.start < viewport.end + margin }.map { $0.point(metric) }
    }

    public func summary(_ metric: AirMetric, in viewport: Viewport) -> Summary? {
        summary(at: metric.rawValue, in: viewport) { metric.rating($0) == .good }
    }

    /// The sum over the viewport of a value that is given for each hour.
    func total(at metric: Int, in viewport: Viewport) -> Double? {
        let all = points(at: metric, in: viewport, every: Double(AirSeries.step)).filter { $0.time > viewport.start && $0.time < viewport.end }.compactMap(\.mean)
        return all.isEmpty ? nil : all.reduce(0, +) * Double(AirSeries.step) / 3600
    }

    func summary(at metric: Int, in viewport: Viewport, isGood: (Double) -> Bool) -> Summary? {
        let step = Double(AirSeries.step)
        let low = max(0, Int((viewport.start / step).rounded(.up)) - quarters.first)
        let high = min(quarters.slots.count, Int((viewport.end / step).rounded(.up)) - quarters.first)
        guard low < high else { return nil }
        var sum = 0.0, count = 0.0, good = 0.0, lowest = Double.infinity, highest = -Double.infinity
        for values in quarters.slots[low..<high] {
            let value = Double(values[metric])
            if value.isNaN { continue }
            sum += value
            count += 1
            lowest = min(lowest, value)
            highest = max(highest, value)
            if isGood(value) { good += 1 }
        }
        return count > 0 ? Summary(mean: sum / count, low: lowest, high: highest, goodShare: good / count) : nil
    }
}
