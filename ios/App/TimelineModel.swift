import FeynmanCore
import Foundation
import Observation
import UIKit

/// Where the timeline is, and how it moves.
@MainActor @Observable
final class TimelineModel {
    /// Changes with every frame, so only the chart itself should read it.
    private(set) var viewport: Viewport
    /// The vertical axis from bottom to top, for each chart on this timeline.
    private(set) var ranges = [0.0...1.0]
    /// Follows the viewport ten times a second, for the numbers around the chart.
    private(set) var shown: Viewport
    /// Where the timeline last came to rest, for everything that takes longer to work out.
    private(set) var settled: Viewport
    /// The period that the picker marks; nil after a pinch.
    private(set) var span: StatisticsSpan?
    private(set) var selection: Double?
    /// Only one timeline has a selection at a time, so that a tap anywhere can clear it.
    private static weak var selected: TimelineModel?

    /// It came to rest after someone moved it. Not observed, because a page that is out of sight would hear of it too late.
    @ObservationIgnored var arrived: () -> Void = {}
    @ObservationIgnored let content: any TimelineContent
    @ObservationIgnored private let clock = FrameClock()
    @ObservationIgnored private var motion = Motion.none
    @ObservationIgnored private var isTouched = false
    @ObservationIgnored private var wasMoved = false
    @ObservationIgnored private var sinceShown = 0.0
    @ObservationIgnored private var unit = ""
    @ObservationIgnored private var today = LocalDay(.now)

    private enum Motion {
        case none
        /// Seconds of the timeline that pass in a second.
        case coasting(Double)
        case gliding(from: Viewport, to: Viewport, elapsed: Double)
    }

    private static let glideTime = 0.45

    init(_ content: any TimelineContent, span: StatisticsSpan) {
        self.content = content
        self.span = span
        let period = StatisticsPeriod(span, around: LocalDay(.now), available: content.available)
        let viewport = Viewport(period.days)
        self.viewport = viewport
        shown = viewport
        settled = viewport
        clock.onFrame = { [weak self] in self?.advance($0) ?? false }
    }

    var limits: ClosedRange<Double> {
        let available = content.available
        return available.lowerBound.start...available.upperBound.adding(1).start
    }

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
        clearSelection()
        viewport = viewport.moved(by: seconds, in: limits)
        wasMoved = true
        changed()
    }

    func zoom(by factor: Double, keeping time: Double, at share: Double) {
        clearSelection()
        if abs(factor - 1) > 0.001 { span = nil }
        viewport = viewport.zoomed(to: viewport.span / factor, keeping: time, at: share, in: limits)
        wasMoved = true
        changed()
    }

    /// Selects a place. The next tap lets go of it, wherever it is.
    func tap(at share: Double) {
        let hadSelection = selection != nil
        Self.tappedElsewhere()
        guard !hadSelection else { return }
        selection = content.place(at: viewport.time(at: share), in: viewport)
        Self.selected = self
    }

    static func tappedElsewhere() {
        selected?.clearSelection()
        selected = nil
    }

    // Not with every move of a finger, because each change lays out the text again.
    private func clearSelection() {
        if selection != nil { selection = nil }
    }

    // MARK: Shortcuts

    func show(_ span: StatisticsSpan) {
        let anchor = selectionInView ?? destination.latest(now: Date.now.timeIntervalSince1970)
        glide(to: StatisticsPeriod(span, around: LocalDay(seconds: anchor), available: content.available))
    }

    func show(_ span: StatisticsSpan, around day: LocalDay) {
        glide(to: StatisticsPeriod(span, around: day, available: content.available))
    }

    func canStep(_ direction: Int) -> Bool {
        direction < 0 ? settled.start > limits.lowerBound + 1 : settled.end < limits.upperBound - 1
    }

    /// Goes to the next calendar period, or on by one width if none is chosen.
    func step(_ direction: Int) {
        // A second tap counts from where the first one leads, not from halfway there.
        let viewport = destination
        guard let span else { return glide(to: viewport.moved(by: Double(direction) * viewport.span, in: limits)) }
        let period = StatisticsPeriod(span, around: LocalDay(seconds: viewport.start + 1), available: content.available)
        // After some dragging, the period at the left edge began earlier and is the first one back.
        if direction < 0, period.days.lowerBound.start < viewport.start - 1 { return glide(to: period) }
        if let next = period.shifted(by: direction, available: content.available) { glide(to: next) }
    }

    private var destination: Viewport {
        if case .gliding(_, let to, _) = motion { return to }
        return viewport
    }

    private func glide(to period: StatisticsPeriod) {
        span = period.span
        glide(to: Viewport(period.days))
    }

    private func glide(to target: Viewport) {
        selection = nil
        wasMoved = true
        if UIAccessibility.isReduceMotionEnabled {
            viewport = target
            motion = .none
        } else {
            motion = .gliding(from: viewport, to: target, elapsed: 0)
        }
        clock.start()
    }

    /// Shows what another timeline shows, even if there are no values for it here.
    func follow(_ target: Viewport, _ span: StatisticsSpan?) {
        guard target != settled else { return }
        // "All" means something else here.
        self.span = span == .all ? nil : span
        selection = nil
        motion = .none
        wasMoved = false
        viewport = target
        shown = target
        settled = target
        changed()
    }

    // MARK: Data

    var period: StatisticsPeriod {
        if let span {
            let period = StatisticsPeriod(span, around: LocalDay(seconds: settled.middle), available: content.available)
            if Viewport(period.days) == settled { return period }
        }
        return StatisticsPeriod(settled)
    }

    /// There is something else to show.
    func refresh() {
        if span == .all { viewport = Viewport(content.available) }
        changed()
    }

    /// Someone who opens the app the next morning wants to see that day.
    func wake() {
        let now = LocalDay(.now)
        if today != now, viewport == Viewport(today...today) { show(.day, around: now) }
        today = now
    }

    // MARK: Frames

    private var selectionInView: Double? { selection.flatMap { (viewport.start...viewport.end).contains($0) ? $0 : nil } }

    private func changed() {
        content.prepare(viewport)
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

        let isScaled = adjustRange(seconds)
        sinceShown += seconds
        // Under a finger the clock keeps running, or every move would count as coming to rest and lay out all the text again.
        if case .none = motion, isScaled, !isTouched {
            shown = viewport
            settled = viewport
            sinceShown = 0
            if wasMoved {
                wasMoved = false
                arrived()
            }
            return false
        }
        if sinceShown > 0.1 {
            if shown != viewport { shown = viewport }
            sinceShown = 0
        }
        return true
    }

    /// Lets the axis follow the visible values. Returns true once it fits them.
    private func adjustRange(_ seconds: Double) -> Bool {
        let scale = content.scale(viewport)
        guard scale.unit == unit, scale.ranges.count == ranges.count, !UIAccessibility.isReduceMotionEnabled else {
            unit = scale.unit
            ranges = scale.ranges
            return true
        }
        let isFitting = zip(ranges, scale.ranges).allSatisfy { range, target in
            max(abs(target.lowerBound - range.lowerBound), abs(target.upperBound - range.upperBound)) <= (target.upperBound - target.lowerBound) * 0.002
        }
        if isFitting {
            if ranges != scale.ranges { ranges = scale.ranges }
            return true
        }
        let share = 1 - exp(-seconds / 0.1)
        ranges = zip(ranges, scale.ranges).map { range, target in
            let low = range.lowerBound + (target.lowerBound - range.lowerBound) * share
            return low...max(low, range.upperBound + (target.upperBound - range.upperBound) * share)
        }
        return false
    }
}
