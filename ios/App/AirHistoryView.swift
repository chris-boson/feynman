import FeynmanCore
import SwiftUI

struct AirHistoryView: View {
    let history: AirHistoryModel
    let enterToken: () -> Void
    @State private var model: TimelineModel

    init(history: AirHistoryModel, span: StatisticsSpan = .day, enterToken: @escaping () -> Void) {
        self.history = history
        self.enterToken = enterToken
        _model = State(initialValue: TimelineModel(history, span: span))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TimelineHeader(title: "History", model: model, hasControls: history.hasToken || history.levels.first != nil)
            if !history.hasToken, history.levels.first == nil {
                VStack(spacing: 12) {
                    Text("The Awair only knows its current values. With your Awair token, the app loads the past ones from Awair's cloud.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Enter token", action: enterToken).buttonStyle(.borderedProminent)
                }
                .card()
            } else {
                TimelineNavigation(model: model).card().pinnedToTop()
                chart.card()
                note
            }
        }
        .pinsInside()
        .onAppear { model.refresh() }
        .background { TimelineRefresher(model: model, revision: { history.revision }) }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(selectedTime ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            ForEach(Array(AirHistoryModel.metrics.enumerated()), id: \.element) { lane, metric in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(metric.name).font(.headline).lineLimit(1).minimumScaleFactor(0.6).layoutPriority(1)
                        Spacer(minLength: 8)
                        value(metric).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    }
                    TimelineChart(model: model, lane: lane, height: 138) { viewport, _ in
                        AirDrawing(points: history.levels.points(metric, in: viewport), metric: metric, selection: model.selection)
                    }
                    .accessibilityElement()
                    .accessibilityLabel("\(metric.name) timeline, \(model.shown.title)")
                    .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: model.selection)
    }

    @ViewBuilder
    private func value(_ metric: AirMetric) -> some View {
        if let selected = selected(metric) {
            Text(selected).font(.subheadline).minimumScaleFactor(0.6)
        } else if let summary = history.levels.summary(metric, in: model.shown) {
            let average = "Average \(metric.text(summary.mean))", full = "\(average), \(Format.percent(summary.goodShare * 100)) good"
            // As much as fits beside the name.
            ViewThatFits(in: .horizontal) {
                Text(full).font(.subheadline)
                Text(full).font(.caption)
                Text(average).font(.subheadline).minimumScaleFactor(0.6)
            }
        } else {
            Text("–").font(.subheadline)
        }
    }

    private var selectedTime: String? {
        guard let time = shownSelection, let point = history.point(AirHistoryModel.metrics[0], at: time, in: model.shown) else { return nil }
        let date = Date(timeIntervalSince1970: point.time)
        let isDay = model.shown.span > 16 * 86400, isWeek = model.shown.span > 400 * 86400
        return isWeek ? "Week around \(date.text(.dateTime.day().month().year()))"
            : date.text(isDay ? .dateTime.weekday().day().month().year() : .dateTime.weekday().day().month().hour().minute())
    }

    private func selected(_ metric: AirMetric) -> String? {
        guard let time = shownSelection, let point = history.point(metric, at: time, in: model.shown) else { return nil }
        guard let mean = point.mean else { return "No value" }
        return metric.text(mean) + (point.high > point.low ? " (\(metric.text(point.low)) to \(metric.text(point.high)))" : "")
    }

    private var shownSelection: Double? { model.selection.flatMap { (model.shown.start...model.shown.end).contains($0) ? $0 : nil } }

    /// Always there, because the page would jump when the last line disappears.
    private var note: some View { noteContent.font(.footnote).foregroundStyle(.secondary).frame(minHeight: 20) }

    @ViewBuilder
    private var noteContent: some View {
        if let error = history.error {
            Label(error, systemImage: "exclamationmark.icloud")
        } else if history.isLoading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading older values, so far back to \(history.available.lowerBound.text(.dateTime.day().month().year()))")
            }
        } else {
            Text("Values since \(history.available.lowerBound.text(.dateTime.day().month().year()))")
        }
    }
}

private struct AirDrawing: TimelineDrawing {
    let points: [AirPoint]
    let metric: AirMetric
    let selection: Double?

    var unit: String { metric.unit }
    var trailingLabels: [String] { [] }

    func ticks(_ range: ClosedRange<Double>) -> [TimelineTickMark] {
        metric.ticks(range).map { TimelineTickMark(position: metric.position($0), value: $0) }
    }

    func draw(_ context: GraphicsContext, _ plot: TimelinePlot) {
        func y(_ value: Double) -> CGFloat { plot.y(metric.position(value)) }
        for limit in metric.limits where plot.range.contains(metric.position(limit.value)) {
            context.stroke(
                Path { path in
                    path.move(to: CGPoint(x: plot.area.minX, y: y(limit.value)))
                    path.addLine(to: CGPoint(x: plot.area.maxX, y: y(limit.value)))
                },
                with: .color(limit.rating.color.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
        }
        for run in points.split(whereSeparator: { $0.mean == nil }) {
            var band = Path()
            band.addLines(run.map { CGPoint(x: plot.x($0.time), y: y($0.high)) } + run.reversed().map { CGPoint(x: plot.x($0.time), y: y($0.low)) })
            band.closeSubpath()
            context.fill(band, with: .color(.discharging.opacity(0.25)))
            var line = Path()
            line.addLines(run.map { CGPoint(x: plot.x($0.time), y: y($0.mean!)) })
            context.stroke(line, with: .color(.discharging), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        if let selection {
            var rule = Path()
            rule.move(to: CGPoint(x: plot.x(selection), y: plot.area.minY))
            rule.addLine(to: CGPoint(x: plot.x(selection), y: plot.area.maxY))
            context.stroke(rule, with: .color(.primary.opacity(0.6)), lineWidth: 1)
        }
    }
}
