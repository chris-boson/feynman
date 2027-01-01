import FeynmanCore
import Foundation
import Observation

/// Power close up, and energy per day, week or month from further away.
@MainActor @Observable
final class EnergyTimeline: TimelineContent {
    @ObservationIgnored let history: HistoryModel
    var subject = UsageSubject.house

    init(history: HistoryModel) { self.history = history }

    var available: ClosedRange<LocalDay> { history.available }

    func prepare(_ viewport: Viewport) {
        guard Detail(span: viewport.span) == .tenMinutes else { return }
        // A day more on each side, so that it is there before it comes into view.
        history.loadClosely(LocalDay(seconds: viewport.start).adding(-1)...LocalDay(seconds: viewport.end).adding(1))
    }

    func scale(_ viewport: Viewport) -> TimelineScale {
        let detail = Detail(span: viewport.span)
        let highest = detail.isPower
            ? history.flows.power(detail, in: viewport, fine: history.fine).map { Double($0.watts?.sum() ?? 0) }.max()
            : history.flows.bars(detail, in: viewport).map { subject.stacked($0.sum.amounts) }.max()
        // Kilowatts can't turn into kilowatt-hours, and the sum of a day can't into that of a month.
        return TimelineScale(unit: detail.isPower ? "power" : "\(detail) \(subject)", range: 0...ChartScale.fitting((highest ?? 0) / 1000).top)
    }

    func place(at time: Double, in viewport: Viewport) -> Double? {
        let detail = Detail(span: viewport.span)
        // Without a curve there is nothing to read off.
        if detail.isPower, history.flows.hasOnlyTotals(at: time) { return nil }
        return detail.isPower ? point(at: time, detail)?.time : bar(at: time, in: viewport).map { ($0.start + $0.end) / 2 }
    }

    func point(at time: Double, _ detail: Detail) -> PowerPoint? {
        let nearby = Viewport(start: time, end: time + Viewport.shortest)
        return history.flows.power(detail, in: nearby, fine: history.fine).min { abs($0.time - time) < abs($1.time - time) }
    }

    func bar(at time: Double, in viewport: Viewport) -> FlowBar? {
        history.flows.bars(Detail(span: viewport.span), in: viewport).first { ($0.start..<$0.end).contains(time) }
    }
}
