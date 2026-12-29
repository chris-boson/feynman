import Foundation

public enum StatisticsSpan: CaseIterable, Sendable { case day, week, month, year, all }

/// The stretch of time that the statistics show.
public struct StatisticsPeriod: Equatable, Sendable {
    /// Nil for a stretch that isn't a calendar period.
    public let span: StatisticsSpan?
    public let days: ClosedRange<LocalDay>

    /// - Parameter available: the first day in the inverter's log up to today.
    public init(_ span: StatisticsSpan, around day: LocalDay, available: ClosedRange<LocalDay>) {
        self.span = span
        switch span {
        case .day: days = day...day
        case .week: days = Self.whole(.weekOfYear, around: day)
        case .month: days = Self.whole(.month, around: day)
        case .year: days = Self.whole(.year, around: day)
        case .all: days = available
        }
    }

    public init(days: ClosedRange<LocalDay>) {
        span = nil
        self.days = days
    }

    /// The days of which at least half is visible.
    public init(_ viewport: Viewport) {
        let first = LocalDay(Date(timeIntervalSince1970: viewport.start + 43200))
        let last = LocalDay(Date(timeIntervalSince1970: viewport.end - 43200))
        let middle = LocalDay(Date(timeIntervalSince1970: viewport.middle))
        self.init(days: first <= last ? first...last : middle...middle)
    }

    private static func whole(_ component: Calendar.Component, around day: LocalDay) -> ClosedRange<LocalDay> {
        let interval = LocalDay.calendar.dateInterval(of: component, for: day.date)!
        return LocalDay(interval.start)...LocalDay(interval.end.addingTimeInterval(-3600))
    }

    public func shifted(by steps: Int, available: ClosedRange<LocalDay>) -> StatisticsPeriod? {
        guard let span else { return nil }
        let day: LocalDay
        switch span {
        case .day: day = days.lowerBound.adding(steps)
        case .week: day = days.lowerBound.adding(7 * steps)
        case .month: day = days.lowerBound.adding(steps, .month)
        case .year: day = days.lowerBound.adding(steps, .year)
        case .all: return nil
        }
        let period = StatisticsPeriod(span, around: day, available: available)
        return period.days.overlaps(available) ? period : nil
    }

    /// The day this one is compared with: a week earlier, or the same date a year earlier.
    func counterpart(of day: LocalDay) -> LocalDay? {
        switch span {
        case .week: day.adding(-7)
        case .day, .month, .year, nil: day.adding(-1, .year)
        case .all: nil
        }
    }
}

/// Everything the statistics show for one period, worked out from the finished days and today.
public struct Statistics: Equatable, Sendable {
    public struct Record: Equatable, Sendable {
        public let day: LocalDay
        public let wattHours: Double
    }

    public struct Comparison: Equatable, Sendable {
        /// Change in percent.
        public let solar: Double?
        public let house: Double?
        public let bought: Double?
        public let days: Int
    }

    public let period: StatisticsPeriod
    public let amounts: EnergyAmounts
    /// Nil if only the totals of some days are known.
    public let car: Double?
    /// Days with a complete log.
    public let completeDays: Int
    public let bestSolar: Record?
    public let highestUse: Record?
    public let lowestUse: Record?
    /// Days on which at least 95 % of the house didn't come from the grid.
    public let independentDays: Int
    public let longestIndependentRun: Int
    public let averagePerDay: EnergyAmounts?
    /// Days with values for each hour.
    public let typicalDays: Int
    /// Mean watt-hours in each hour of the day.
    public let typicalHouse: [Double]
    public let typicalSolar: [Double]
    public let comparison: Comparison?

    public init(_ period: StatisticsPeriod, from history: [LocalDay: EnergyDay]) {
        let days = history.values.filter { period.days.contains($0.day) && $0.coverage > 0 }.sorted { $0.day < $1.day }
        let complete = days.filter(\.isComplete)
        let independent = complete.filter { ($0.amounts.selfSufficiency ?? 0) >= 95 }

        self.period = period
        amounts = days.map(\.amounts).reduce(EnergyAmounts(), +)
        car = days.contains(where: \.isTotal) ? nil : days.map(\.car).reduce(0, +)
        completeDays = complete.count
        bestSolar = complete.max { $0.amounts.solar < $1.amounts.solar }.map { Record(day: $0.day, wattHours: $0.amounts.solar) }
        highestUse = complete.max { $0.amounts.house < $1.amounts.house }.map { Record(day: $0.day, wattHours: $0.amounts.house) }
        lowestUse = complete.min { $0.amounts.house < $1.amounts.house }.map { Record(day: $0.day, wattHours: $0.amounts.house) }
        independentDays = independent.count
        longestIndependentRun = Self.longestRun(independent.map(\.day))
        averagePerDay = complete.isEmpty ? nil : complete.map(\.amounts).reduce(EnergyAmounts(), +).divided(by: complete.count)
        typicalDays = complete.filter { !$0.isTotal }.count
        typicalHouse = Self.meanHours(complete.map(\.houseByHour))
        typicalSolar = Self.meanHours(complete.map(\.solarByHour))
        comparison = Self.compare(period, complete, history)
    }

    /// Compares only days that have a counterpart, so that half a month isn't held against a whole one.
    private static func compare(_ period: StatisticsPeriod, _ days: [EnergyDay], _ history: [LocalDay: EnergyDay]) -> Comparison? {
        let pairs = days.compactMap { day -> (EnergyDay, EnergyDay)? in
            guard let other = period.counterpart(of: day.day).flatMap({ history[$0] }), other.isComplete else { return nil }
            return (day, other)
        }
        guard !pairs.isEmpty, pairs.count * 10 >= days.count * 9 else { return nil }
        func change(_ value: (EnergyAmounts) -> Double) -> Double? {
            let before = pairs.map { value($0.1.amounts) }.reduce(0, +)
            // Percentages of next to nothing say nothing.
            guard before > 500 else { return nil }
            return (pairs.map { value($0.0.amounts) }.reduce(0, +) / before - 1) * 100
        }
        return Comparison(solar: change(\.solar), house: change(\.house), bought: change(\.bought), days: pairs.count)
    }

    private static func longestRun(_ days: [LocalDay]) -> Int {
        var longest = 0, run = 0
        var last: LocalDay?
        for day in days {
            run = last?.adding(1) == day ? run + 1 : 1
            longest = max(longest, run)
            last = day
        }
        return longest
    }

    private static func meanHours(_ days: [[Double]]) -> [Double] {
        let days = days.filter { !$0.isEmpty }
        guard !days.isEmpty else { return [] }
        return (0..<24).map { hour in days.map { $0[hour] }.reduce(0, +) / Double(days.count) }
    }
}

extension EnergyAmounts {
    func divided(by count: Int) -> EnergyAmounts {
        var result = self
        for path in [\EnergyAmounts.solar, \.houseFromSolar, \.houseFromBattery, \.houseFromGrid, \.bought, \.fedIn, \.batteryIn, \.batteryOut] {
            result[keyPath: path] /= Double(count)
        }
        return result
    }
}
