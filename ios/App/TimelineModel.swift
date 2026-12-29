import FeynmanCore
import Foundation
import Observation
import UIKit

/// Where the timeline is, and how it moves.
@MainActor @Observable
final class TimelineModel {
    /// Changes with every frame, so only the chart itself should read it.
    private(set) var viewport: Viewport
    /// The top of the chart in kW or kWh.
    private(set) var top = 1.0
    /// Follows the viewport ten times a second, for the numbers around the chart.
    private(set) var shown: Viewport
    /// Where the timeline last came to rest, for everything that takes longer to work out.
    private(set) var settled: Viewport
    /// The period that the picker marks; nil after a pinch.
    private(set) var span: StatisticsSpan?
    var selection: Double?
    var subject = UsageSubject.house { didSet { changed() } }

    @ObservationIgnored let history: HistoryModel
    @ObservationIgnored private let clock = FrameClock()
    @ObservationIgnored private var motion = Motion.none
    @ObservationIgnored private var isTouched = false
    @ObservationIgnored private var sinceShown = 0.0
    @ObservationIgnored private var topUnit = ""
    @ObservationIgnored private var today = LocalDay(.now)

    private enum Motion {
        case none
        /// Seconds of the timeline that pass in a second.
        case coasting(Double)
        case gliding(from: Viewport, to: Viewport, elapsed: Double)
    }

    private static let glideTime = 0.45

    init(history: HistoryModel, span: StatisticsSpan) {
        self.history = history
        self.span = span
        let period = StatisticsPeriod(span, around: LocalDay(.now), available: history.available)
        viewport = Viewport(period.days)
        shown = viewport
        settled = viewport
        clock.onFrame = { [weak self] in self?.advance($0) ?? false }
    }

    var limits: ClosedRange<Double> {
        let available = history.available
        return available.lowerBound.start...available.upperBound.adding(1).start
    }

    var detail: Detail { Detail(span: viewport.span) }

    // MARK: Fingers

    func touch() {
        isTouched = true
        motion = .none
    }

    /// - Parameter velocity: of the timeline, in seconds of history a second.
    func release(velocity: Double = 0) {
        isTouched = false
        motion = abs(velocity) > viewport.span * 0.1 ? .coasting(velocity) : .none
        clock.start()
    }

    func drag(by seconds: Double) {
        viewport = viewport.moved(by: seconds, in: limits)
        changed()
    }

    func zoom(by factor: Double, keeping time: Double, at share: Double) {
        if abs(factor - 1) > 0.001 { span = nil }
        viewport = viewport.zoomed(to: viewport.span / factor, keeping: time, at: share, in: limits)
        changed()
    }

    /// Selects a place or a bar; a second tap lets go of it.
    func tap(at share: Double) {
        let time = viewport.time(at: share)
        if !detail.isPower, let selection, let bar = bar(at: selection), bar == self.bar(at: time) {
            self.selection = nil
        } else {
            selection = time
        }
    }

    // MARK: Shortcuts

    func show(_ span: StatisticsSpan) {
        let now = Date.now.timeIntervalSince1970
        let anchor = selectionInView ?? ((viewport.start...viewport.end).contains(now) ? now : viewport.middle)
        glide(to: StatisticsPeriod(span, around: day(at: anchor), available: history.available))
    }

    func show(_ day: LocalDay) {
        glide(to: StatisticsPeriod(.day, around: day, available: history.available))
    }

    /// Zooms to one bar.
    func open(_ bar: FlowBar) {
        let span: StatisticsSpan = detail == .days ? .day : detail == .weeks ? .week : .month
        glide(to: StatisticsPeriod(span, around: day(at: (bar.start + bar.end) / 2), available: history.available))
    }

    func canStep(_ direction: Int) -> Bool {
        direction < 0 ? settled.start > limits.lowerBound + 1 : settled.end < limits.upperBound - 1
    }

    /// Goes to the next calendar period, or on by one width if none is chosen.
    func step(_ direction: Int) {
        guard let span else { return glide(to: viewport.moved(by: Double(direction) * viewport.span, in: limits)) }
        let period = StatisticsPeriod(span, around: day(at: viewport.start + 1), available: history.available)
        // After some dragging, the period at the left edge began earlier and is the first one back.
        if direction < 0, period.days.lowerBound.start < viewport.start - 1 { return glide(to: period) }
        if let next = period.shifted(by: direction, available: history.available) { glide(to: next) }
    }

    private func glide(to period: StatisticsPeriod) {
        span = period.span
        glide(to: Viewport(period.days))
    }

    private func glide(to target: Viewport) {
        selection = nil
        if UIAccessibility.isReduceMotionEnabled {
            viewport = target
            motion = .none
        } else {
            motion = .gliding(from: viewport, to: target, elapsed: 0)
        }
        clock.start()
    }

    // MARK: Data

    var period: StatisticsPeriod {
        if let span {
            let period = StatisticsPeriod(span, around: day(at: settled.middle), available: history.available)
            if Viewport(period.days) == settled { return period }
        }
        return StatisticsPeriod(settled)
    }

    func bar(at time: Double) -> FlowBar? {
        history.flows.bars(detail, in: viewport).first { ($0.start..<$0.end).contains(time) }
    }

    /// New values arrived.
    func refresh() {
        if span == .all { viewport = Viewport(history.available) }
        changed()
    }

    /// Someone who opens the app the next morning wants to see that day.
    func wake() {
        let now = LocalDay(.now)
        if today != now, viewport == Viewport(today...today) { show(now) }
        today = now
    }

    // MARK: Frames

    private var selectionInView: Double? { selection.flatMap { (viewport.start...viewport.end).contains($0) ? $0 : nil } }

    private func day(at time: Double) -> LocalDay { LocalDay(Date(timeIntervalSince1970: time)) }

    private func changed() {
        if detail == .tenMinutes {
            // A day more on each side, so that it is there before it comes into view.
            history.loadClosely(day(at: viewport.start).adding(-1)...day(at: viewport.end).adding(1))
        }
        clock.start()
    }

    private func advance(_ seconds: Double) -> Bool {
        switch motion {
        case .none: break
        case .coasting(let velocity):
            let before = viewport
            viewport = viewport.moved(by: velocity * seconds, in: limits)
            // The same slowing down as in a scroll view.
            let slower = velocity * pow(0.998, seconds * 1000)
            motion = viewport == before || abs(slower) < viewport.span * 0.02 ? .none : .coasting(slower)
            changed()
        case .gliding(let from, let to, let elapsed):
            let progress = min(1, (elapsed + seconds) / Self.glideTime)
            viewport = progress < 1 ? from.blended(to: to, 1 - pow(1 - progress, 3)) : to
            motion = progress < 1 ? .gliding(from: from, to: to, elapsed: elapsed + seconds) : .none
            changed()
        }

        let isScaled = adjustTop(seconds)
        sinceShown += seconds
        if case .none = motion, isScaled {
            shown = viewport
            if !isTouched { settled = viewport }
            sinceShown = 0
            return false
        }
        if sinceShown > 0.1 {
            shown = viewport
            sinceShown = 0
        }
        return true
    }

    /// Lets the scale follow the highest visible value. Returns true once it is there.
    private func adjustTop(_ seconds: Double) -> Bool {
        let detail = detail
        let unit = detail.isPower ? "power" : "\(detail) \(subject)"
        let highest = detail.isPower
            ? history.flows.power(detail, in: viewport, fine: history.fine).map { Double($0.watts?.sum() ?? 0) }.max()
            : history.flows.bars(detail, in: viewport).map { subject.total($0.sum.amounts) }.max()
        let target = ChartScale.fitting((highest ?? 0) / 1000).top
        // Kilowatts can't turn into kilowatt-hours, and the sum of a day can't into that of a month.
        if unit != topUnit || UIAccessibility.isReduceMotionEnabled {
            topUnit = unit
            top = target
        } else if abs(top - target) > target * 0.002 {
            top += (target - top) * (1 - exp(-seconds / 0.1))
            return false
        } else if top != target {
            top = target
        }
        return true
    }
}
