import Foundation

/// The stretch of time that a timeline shows, in seconds since 1970.
public struct Viewport: Equatable, Sendable {
    public static let shortest = 3 * 3600.0

    public private(set) var start: Double
    public private(set) var span: Double
    public var end: Double { start + span }
    public var middle: Double { start + span / 2 }

    /// The newest moment in it that isn't in the future. Another span is chosen around it.
    public func latest(now: Double) -> Double { max(start, min(end - 1, now)) }

    public init(start: Double, end: Double) {
        self.start = start
        span = max(Self.shortest, end - start)
    }

    public init(_ days: ClosedRange<LocalDay>) {
        self.init(start: days.lowerBound.start, end: days.upperBound.adding(1).start)
    }

    /// Moves inside the limits. A period may reach past them, such as this month's end, but can't be moved further out.
    public func moved(by seconds: Double, in limits: ClosedRange<Double>) -> Viewport {
        var moved = self
        let latest = max(limits.upperBound, end) - span
        let earliest = min(limits.lowerBound, start, latest)
        moved.start = min(max(start + seconds, earliest), latest)
        return moved
    }

    /// Changes the span and keeps `time` at the same share of the width.
    public func zoomed(to newSpan: Double, keeping time: Double, at share: Double, in limits: ClosedRange<Double>) -> Viewport {
        var zoomed = self
        let low = min(limits.lowerBound, start), high = max(limits.upperBound, end)
        zoomed.span = min(max(newSpan, Self.shortest), high - low)
        zoomed.start = min(max(time - share * zoomed.span, low), high - zoomed.span)
        return zoomed
    }

    /// For animations: the span changes by equal factors, which looks even.
    public func blended(to other: Viewport, _ progress: Double) -> Viewport {
        let span = self.span * pow(other.span / self.span, progress)
        // Ties the movement to the span, so that a zoom runs straight into its target.
        let share = abs(other.span - self.span) < 1 ? progress : (span - self.span) / (other.span - self.span)
        let start = self.start + (other.start - self.start) * share
        return Viewport(start: start, end: start + span)
    }

    public func share(of time: Double) -> Double { (time - start) / span }
    public func time(at share: Double) -> Double { start + share * span }
}

/// How finely a timeline is drawn, so that it never draws more than fits the screen.
public enum Detail: Equatable, Sendable {
    case tenMinutes, hours, days, weeks, months

    public init(span: Double) {
        switch span / 86400 {
        case ...2.5: self = .tenMinutes
        case ...12: self = .hours
        case ...75: self = .days
        case ...250: self = .weeks
        default: self = .months
        }
    }

    /// Power as areas close up, energy as bars from further away.
    public var isPower: Bool { self == .tenMinutes || self == .hours }
}

public struct TimelineTick: Equatable, Sendable {
    public let time: Double
    public let label: String
    /// A new day among hours, a new month among days, a new year among months.
    public let isMajor: Bool

    public static func ticks(for viewport: Viewport) -> [TimelineTick] {
        switch viewport.span / 86400 {
        case ...0.4: hours(viewport, every: 1)
        case ...1.2: hours(viewport, every: 3)
        case ...2.2: hours(viewport, every: 6)
        case ...3.5: hours(viewport, every: 12)
        case ...5: days(viewport, every: 1)
        case ...12: days(viewport, every: 2)
        case ...45: days(viewport, every: 7)
        case ...75: days(viewport, every: 14)
        case ...240: months(viewport, every: 1)
        case ...1000: months(viewport, every: 3)
        default: months(viewport, every: 12)
        }
    }

    private static func hours(_ viewport: Viewport, every step: Int) -> [TimelineTick] {
        var ticks: [TimelineTick] = []
        var day = LocalDay(Date(timeIntervalSince1970: viewport.start))
        while day.start <= viewport.end {
            for hour in stride(from: 0, to: 24, by: step) {
                // By the clock, so that it also fits the days with 23 and 25 hours.
                let parts = DateComponents(year: day.year, month: day.month, day: day.day, hour: hour)
                let time = LocalDay.calendar.date(from: parts)!.timeIntervalSince1970
                guard time >= viewport.start, time <= viewport.end else { continue }
                ticks.append(TimelineTick(time: time, label: hour == 0 ? text(day, dayStyle) : "\(hour)", isMajor: hour == 0))
            }
            day = day.adding(1)
        }
        return ticks
    }

    /// Counts from a fixed Monday, so that the same days keep their labels while the timeline moves.
    private static func days(_ viewport: Viewport, every step: Int) -> [TimelineTick] {
        let monday = LocalDay(year: 2020, month: 1, day: 6)
        let passed = monday.days(until: LocalDay(Date(timeIntervalSince1970: viewport.start)))
        return ticks(viewport, from: monday.adding(Int((Double(passed) / Double(step)).rounded(.down)) * step), next: { $0.adding(step) }) {
            TimelineTick(time: $0.start, label: text($0, step < 7 ? dayStyle : dateStyle), isMajor: step == 1 && $0.day == 1)
        }
    }

    private static func months(_ viewport: Viewport, every step: Int) -> [TimelineTick] {
        let year = LocalDay(Date(timeIntervalSince1970: viewport.start)).year
        return ticks(viewport, from: LocalDay(year: year, month: 1, day: 1), next: { $0.adding(step, .month) }) {
            let isYear = $0.month == 1
            return TimelineTick(time: $0.start, label: isYear ? "\($0.year)" : text($0, monthStyle), isMajor: isYear)
        }
    }

    private static func ticks(
        _ viewport: Viewport, from first: LocalDay, next: @escaping (LocalDay) -> LocalDay, tick: (LocalDay) -> TimelineTick
    ) -> [TimelineTick] {
        sequence(first: first, next: next).prefix { $0.start <= viewport.end }.filter { $0.start >= viewport.start }.map(tick)
    }

    private static let dayStyle = style(.dateTime.weekday(.abbreviated).day())
    private static let dateStyle = style(.dateTime.day().month(.abbreviated))
    private static let monthStyle = style(.dateTime.month(.abbreviated))

    private static func style(_ style: Date.FormatStyle) -> Date.FormatStyle {
        var style = style
        style.timeZone = LocalDay.calendar.timeZone
        return style
    }

    private static func text(_ day: LocalDay, _ style: Date.FormatStyle) -> String { day.date.formatted(style) }
}
