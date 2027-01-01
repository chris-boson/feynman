import Foundation

/// Energy that flowed during some time, in a form that adds up fast enough to be summed for every frame.
public struct FlowSum: Equatable, Sendable {
    private var values = SIMD16<Float>()

    public init() {}

    init(_ row: LogRow, seconds: Double, carW: Double = 0) {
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
        let house = direct + discharging + grid
        guard carW > 0, house > 0 else { return }
        // Nobody can tell which device used the solar power, so all of them share it.
        add(10, carW * direct / house)
        add(11, carW * discharging / house)
        add(12, carW * grid / house)
    }

    /// Takes the heating rod out of the house. It only follows the solar power that is left over, so that counts first.
    func separating(rod wattHours: Double) -> FlowSum {
        var sum = self, left = min(Float(wattHours), max(0, values[0] + values[1] + values[2]))
        for source in 0..<3 {
            let part = min(left, max(0, values[source]))
            sum.values[13 + source] = part
            left -= part
        }
        // The car was recognized without knowing about the rod.
        let house = Float(sum.amounts.house), car = Float(self.car)
        if car > max(0, house) { for part in 10...12 { sum.values[part] *= max(0, house) / car } }
        return sum
    }

    /// A total without anything about the time of day. It has no hours, so it can't be drawn as power.
    init(_ amounts: EnergyAmounts) {
        let parts = [
            amounts.houseFromSolar, amounts.houseFromBattery, amounts.houseFromGrid, amounts.batteryIn,
            amounts.fedIn, amounts.solar, amounts.bought,
        ]
        for (index, value) in parts.enumerated() { values[index] = Float(value) }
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
    /// Watt-hours that probably went into the car. Zero where only a daily total is known.
    public var car: Double { carFromSolar + carFromBattery + carFromGrid }
    public var carFromSolar: Double { Double(values[10]) }
    public var carFromBattery: Double { Double(values[11]) }
    public var carFromGrid: Double { Double(values[12]) }
    /// Watt-hours of the heating rod, where it was measured.
    public var rod: Double { Double(values[13] + values[14] + values[15]) }
    public var batteryPercent: Double? { values[8] > 0 ? Double(values[7] / values[8]) : nil }

    /// Watt-hours of the parts that are stacked in a chart: direct use, heating rod, discharging, grid, charging, fed in.
    public var stack: SIMD8<Float> {
        SIMD8(values[0] - values[13], values[13] + values[14] + values[15], values[1] - values[14], values[2] - values[15], values[3], values[4], 0, 0)
    }
    public var stacked: Double { Double(stack.sum()) }

    public var amounts: EnergyAmounts {
        var amounts = EnergyAmounts()
        amounts.houseFromSolar = Double(values[0] - values[13])
        amounts.houseFromBattery = Double(values[1] - values[14])
        amounts.houseFromGrid = Double(values[2] - values[15])
        amounts.rodFromSolar = Double(values[13])
        amounts.rodFromBattery = Double(values[14])
        amounts.rodFromGrid = Double(values[15])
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
        let durations = InverterLog.durations(rows), car = CarCharging.watts(rows, durations)
        for (index, row) in rows.enumerated() {
            let seconds = durations[index]
            let middle = row.time.timeIntervalSince1970 - seconds / 2
            let bin = Int((middle / Double(step)).rounded(.down))
            bins[bin] = (bins[bin] ?? FlowSum()) + FlowSum(row, seconds: seconds, carW: car[index])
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

    func separated(from rod: RodHistory) -> HourlySeries {
        var series = self
        for index in slots.indices {
            let start = Double(first + index) * 3600
            if let energy = rod.wattHours(from: start, to: start + 3600), energy > 0 { series.slots[index] = slots[index].separating(rod: energy) }
        }
        return series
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
    public var day: LocalDay { LocalDay(seconds: start) }
}

/// Mean power around one moment. Without watts where the log has a gap.
public struct PowerPoint: Equatable, Sendable {
    public let time: Double
    /// Direct use, heating rod, discharging, grid, charging, fed in. The others are without the rod.
    public let watts: SIMD8<Float>?
    public let batteryPercent: Double?
    /// Nil where the rod wasn't measured.
    public let rodW: Double?
    /// Probably went into the car. A part of direct use, discharging and grid.
    public let carW: Double

    init(time: Double, _ sum: FlowSum, isRodKnown: Bool) {
        self.time = time
        watts = sum.hours > 0 ? sum.stack / Float(sum.hours) : nil
        rodW = isRodKnown && sum.hours > 0 ? sum.rod / sum.hours : nil
        carW = sum.hours > 0 ? sum.car / sum.hours : 0
        batteryPercent = sum.batteryPercent
    }
}

/// The whole history in the levels of detail that the timeline draws.
public struct FlowHistory: Equatable, Sendable {
    public let hours: HourlySeries
    public let days: [FlowBar]
    public let weeks: [FlowBar]
    public let months: [FlowBar]
    /// Days from before the log.
    private let totals: [FlowBar]
    private let logStart: Double
    private let rod: RodHistory

    /// - Parameter totals: days of which only the sum is known. Where there are hours, those count.
    public init(hours: HourlySeries = HourlySeries(), totals: [LocalDay: EnergyAmounts] = [:], rod: RodHistory = RodHistory()) {
        let hours = hours.separated(from: rod)
        self.rod = rod
        self.hours = hours
        let logStart = hours.slots.isEmpty ? .infinity : LocalDay(seconds: Double(hours.first) * 3600).start
        let last = max(hours.slots.isEmpty ? 0 : Double(hours.first + hours.slots.count) * 3600, totals.keys.max()?.adding(1).start ?? 0)
        var days: [FlowBar] = []
        var day = Self.earlier(totals.keys.min(), hours.slots.isEmpty ? nil : LocalDay(seconds: logStart))
        while let current = day, current.start < last {
            let next = current.adding(1)
            let sum = current.start < logStart ? totals[current].map { FlowSum($0).separating(rod: rod.wattHours(from: current.start, to: next.start) ?? 0) } ?? FlowSum() : hours.sum(from: current.start, to: next.start)
            days.append(FlowBar(start: current.start, end: next.start, sum: sum))
            day = next
        }
        self.totals = days.filter { $0.start < logStart }
        self.logStart = logStart
        self.days = days
        weeks = Self.group(days, by: .weekOfYear)
        months = Self.group(days, by: .month)
    }

    private static func earlier(_ a: LocalDay?, _ b: LocalDay?) -> LocalDay? {
        guard let a, let b else { return a ?? b }
        return min(a, b)
    }

    /// Days that are only partly inside count in proportion.
    public func sum(from start: Double, to end: Double) -> FlowSum {
        totals.reduce(hours.sum(from: start, to: end)) { sum, day in
            guard day.end > start, day.start < end else { return sum }
            let inside = min(end, day.end) - max(start, day.start)
            return sum + day.sum * (inside / (day.end - day.start))
        }
    }

    /// The share of that time, up to the last hour of the history, for which the rod was measured.
    public func rodCoverage(from start: Double, to end: Double) -> Double {
        let end = min(end, max(Double(hours.first + hours.slots.count) * 3600, totals.last?.end ?? 0))
        return rod.measuredShare(from: max(start, days.first?.start ?? start), to: end)
    }

    public func hasOnlyTotals(at time: Double) -> Bool { time < logStart && time >= totals.first?.start ?? .infinity }

    /// When the log takes over from the daily totals, if there are any.
    public var totalsEnd: Double? { totals.isEmpty || logStart == .infinity ? nil : logStart }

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
            // It comes in quarter hours.
            let quarter = (time / 900).rounded(.down) * 900
            guard step < 3600, let sum = fine[bin] else {
                // The hours are already without the rod.
                let start = Double(hour) * 3600
                return PowerPoint(time: time, hours[hour], isRodKnown: rod.wattHours(from: start, to: start + 3600) != nil)
            }
            let rodW = rod.wattHours(from: quarter, to: quarter + 900).map { $0 * 4 }
            return PowerPoint(time: time, sum.separating(rod: (rodW ?? 0) * sum.hours), isRodKnown: rodW != nil)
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
