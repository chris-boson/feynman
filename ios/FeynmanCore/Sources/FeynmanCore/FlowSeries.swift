import Foundation

/// Energy that flowed during some time, in a form that adds up fast enough to be summed for every frame.
public struct FlowSum: Equatable, Sendable {
    private var values = SIMD16<Float>()

    public init() {}

    init(_ row: LogRow, seconds: Double) {
        let hours = seconds / 3600
        func add(_ index: Int, _ watts: Double) { values[index] = Float(watts * hours) }
        let direct = row.houseFromSolarW ?? 0, discharging = row.houseFromBatteryW ?? 0
        let grid = row.houseFromGridW ?? 0, inverter = row.inverterW ?? 0
        add(0, direct)
        add(1, discharging)
        add(2, grid)
        add(3, max(0, -(row.batteryW ?? 0)))
        add(4, max(0, inverter - discharging - direct))
        add(5, row.solarW ?? 0)
        add(6, grid + max(0, -inverter))
        if let percent = row.batteryPercent {
            add(7, percent)
            values[8] = Float(hours)
        }
        values[9] = Float(hours)
    }

    public static func + (a: FlowSum, b: FlowSum) -> FlowSum {
        var sum = a
        sum.values += b.values
        return sum
    }

    static func * (a: FlowSum, factor: Double) -> FlowSum {
        var part = a
        part.values *= Float(factor)
        return part
    }

    /// Hours for which there are values.
    public var hours: Double { Double(values[9]) }
    public var batteryPercent: Double? { values[8] > 0 ? Double(values[7] / values[8]) : nil }

    /// Watt-hours of the parts that are stacked in a chart: direct use, discharging, grid, charging, fed in.
    public var stack: SIMD8<Float> { values.lowHalf.replacing(with: 0, where: SIMD8<Int32>(0, 1, 2, 3, 4, 5, 6, 7) .> 4) }
    public var stacked: Double { Double(stack.sum()) }

    public var amounts: EnergyAmounts {
        var amounts = EnergyAmounts()
        amounts.houseFromSolar = Double(values[0])
        amounts.houseFromBattery = Double(values[1])
        amounts.houseFromGrid = Double(values[2])
        amounts.batteryIn = Double(values[3])
        amounts.fedIn = Double(values[4])
        amounts.solar = Double(values[5])
        amounts.bought = Double(values[6])
        amounts.batteryOut = Double(values[1])
        return amounts
    }

    /// Adds up rows in steps of so many seconds since 1970. Whole hours fit Berlin's hours too.
    static func bins(_ rows: [LogRow], seconds step: Int) -> [Int: FlowSum] {
        var bins: [Int: FlowSum] = [:]
        for (row, seconds) in zip(rows, InverterLog.durations(rows)) {
            let middle = row.time.timeIntervalSince1970 - seconds / 2
            let bin = Int((middle / Double(step)).rounded(.down))
            bins[bin] = (bins[bin] ?? FlowSum()) + FlowSum(row, seconds: seconds)
        }
        return bins
    }
}

/// Every hour of the history, without gaps in the numbering. A year takes about half a megabyte.
public struct HourlySeries: Equatable, Sendable {
    private(set) var first = 0
    private(set) var slots: [FlowSum] = []

    public init() {}

    public subscript(hour: Int) -> FlowSum {
        let index = hour - first
        return slots.indices.contains(index) ? slots[index] : FlowSum()
    }

    mutating func merge(_ bins: [Int: FlowSum]) {
        guard let low = bins.keys.min(), let high = bins.keys.max() else { return }
        if slots.isEmpty { first = low }
        if low < first {
            slots.insert(contentsOf: repeatElement(FlowSum(), count: first - low), at: 0)
            first = low
        }
        let missing = high - (first + slots.count) + 1
        if missing > 0 { slots.append(contentsOf: repeatElement(FlowSum(), count: missing)) }
        for (hour, sum) in bins { slots[hour - first] = sum }
    }

    /// Hours that are only partly inside count in proportion.
    public func sum(from start: Double, to end: Double) -> FlowSum {
        let low = max(first, Int((start / 3600).rounded(.down))), high = min(first + slots.count, Int((end / 3600).rounded(.up)))
        guard low < high else { return FlowSum() }
        return (low..<high).reduce(FlowSum()) { total, hour in
            let overlap = min(end, Double(hour + 1) * 3600) - max(start, Double(hour) * 3600)
            return total + (overlap >= 3600 ? slots[hour - first] : slots[hour - first] * (overlap / 3600))
        }
    }

    // A plain copy of memory, because this file is only a cache for the same phone.
    var data: Data {
        var data = withUnsafeBytes(of: Int64(first)) { Data($0) }
        slots.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    init?(data: Data) {
        let size = MemoryLayout<FlowSum>.stride
        guard data.count >= 8, (data.count - 8) % size == 0 else { return nil }
        first = Int(data.withUnsafeBytes { $0.loadUnaligned(as: Int64.self) })
        slots = Array(repeating: FlowSum(), count: (data.count - 8) / size)
        _ = slots.withUnsafeMutableBytes { data.copyBytes(to: $0, from: 8..<data.count) }
    }
}

/// Ten-minute values of the days that were looked at closely.
public struct FineSeries: Sendable {
    public static let step = 600
    private static let perChunk = 144
    private var chunks: [Int: [FlowSum?]] = [:]

    public init() {}

    /// Nil where the day hasn't been loaded; an empty sum where the log has a gap.
    public subscript(bin: Int) -> FlowSum? { chunks[bin / Self.perChunk]?[bin % Self.perChunk] }

    public mutating func set(_ day: LocalDay, _ rows: [LogRow]) {
        let bins = FlowSum.bins(rows, seconds: Self.step)
        for bin in Int(day.start) / Self.step..<Int(day.adding(1).start) / Self.step {
            chunks[bin / Self.perChunk, default: Array(repeating: nil, count: Self.perChunk)][bin % Self.perChunk] = bins[bin] ?? FlowSum()
        }
    }
}

public struct FlowBar: Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let sum: FlowSum
    public var day: LocalDay { LocalDay(Date(timeIntervalSince1970: start)) }
}

/// Mean power around one moment. Without watts where the log has a gap.
public struct PowerPoint: Equatable, Sendable {
    public let time: Double
    /// Direct use, discharging, grid, charging, fed in.
    public let watts: SIMD8<Float>?
    public let batteryPercent: Double?

    init(time: Double, _ sum: FlowSum) {
        self.time = time
        watts = sum.hours > 0 ? sum.stack / Float(sum.hours) : nil
        batteryPercent = sum.batteryPercent
    }
}

/// The whole history in the levels of detail that the timeline draws.
public struct FlowHistory: Equatable, Sendable {
    public let hours: HourlySeries
    public let days: [FlowBar]
    public let weeks: [FlowBar]
    public let months: [FlowBar]

    public init(hours: HourlySeries = HourlySeries()) {
        self.hours = hours
        guard !hours.slots.isEmpty else {
            days = []
            weeks = []
            months = []
            return
        }
        let last = Double(hours.first + hours.slots.count) * 3600
        var days: [FlowBar] = []
        var day = LocalDay(Date(timeIntervalSince1970: Double(hours.first) * 3600))
        while day.start < last {
            let next = day.adding(1)
            days.append(FlowBar(start: day.start, end: next.start, sum: hours.sum(from: day.start, to: next.start)))
            day = next
        }
        self.days = days
        weeks = Self.group(days, by: .weekOfYear)
        months = Self.group(days, by: .month)
    }

    /// Bars that are at least partly visible.
    public func bars(_ detail: Detail, in viewport: Viewport) -> [FlowBar] {
        let all = switch detail {
        case .tenMinutes, .hours: [FlowBar]()
        case .days: days
        case .weeks: weeks
        case .months: months
        }
        return all.filter { $0.end > viewport.start && $0.start < viewport.end }
    }

    /// The curve inside the viewport and one step beyond each edge. Days that aren't loaded closely yet show hourly means.
    public func power(_ detail: Detail, in viewport: Viewport, fine: FineSeries) -> [PowerPoint] {
        let step = detail == .tenMinutes ? FineSeries.step : 3600
        let first = Int((viewport.start / Double(step)).rounded(.down)) - 1, last = Int((viewport.end / Double(step)).rounded(.up))
        return (first...last).map { bin in
            let time = (Double(bin) + 0.5) * Double(step)
            let hour = step == 3600 ? bin : Int((time / 3600).rounded(.down))
            return PowerPoint(time: time, (step == 3600 ? nil : fine[bin]) ?? hours[hour])
        }
    }

    private static func group(_ days: [FlowBar], by unit: Calendar.Component) -> [FlowBar] {
        var bars: [FlowBar] = []
        var interval = DateInterval(start: .distantPast, duration: 0)
        for day in days {
            let date = Date(timeIntervalSince1970: day.start)
            if let bar = bars.last, date < interval.end {
                bars[bars.count - 1] = FlowBar(start: bar.start, end: bar.end, sum: bar.sum + day.sum)
            } else {
                interval = LocalDay.calendar.dateInterval(of: unit, for: date)!
                bars.append(FlowBar(start: interval.start.timeIntervalSince1970, end: interval.end.timeIntervalSince1970, sum: day.sum))
            }
        }
        return bars
    }
}
