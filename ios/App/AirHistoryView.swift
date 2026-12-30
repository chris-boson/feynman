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
            Text("History").font(.title2.bold())
            if !history.hasToken, history.levels.first == nil {
                VStack(spacing: 12) {
                    Text("The Awair only knows its current values. With your Awair token, the app loads the past ones from Awair's cloud.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Enter token", action: enterToken).buttonStyle(.borderedProminent)
                }
                .card()
            } else {
                TimelineNavigation(model: model).card()
                chart.card()
                note
            }
        }
        .onAppear { model.refresh() }
        .background { TimelineRefresher(model: model, revision: { history.revision }) }
        .onChange(of: history.metrics) {
            model.selection = nil
            model.refresh()
        }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(selectedTime ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                AirChoice(history: history)
            }
            ForEach(history.metrics, id: \.self) { metric in
                let summary = history.levels.summary(metric, in: model.shown)
                VStack(alignment: .leading, spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) { heading(metric, summary) }
                        VStack(alignment: .leading, spacing: 2) { heading(metric, summary) }
                    }
                    if history.metrics.count == 1 { figures(metric, summary) }
                    lane(metric)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: model.selection)
    }

    @ViewBuilder
    private func heading(_ metric: AirMetric, _ summary: AirLevels.Summary?) -> some View {
        Text(metric.name).font(.headline)
        Spacer(minLength: 0)
        Text(selected(metric) ?? (history.metrics.count == 1 ? " " : summary.map { "Average \(metric.text($0.mean))" } ?? "–"))
            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }

    private func figures(_ metric: AirMetric, _ summary: AirLevels.Summary?) -> some View {
        HStack(alignment: .top) {
            figure("Average", summary.map { metric.text($0.mean) })
            figure("Lowest", summary.map { metric.text($0.low) })
            figure("Highest", summary.map { metric.text($0.high) })
            figure("Good", summary.map { Format.percent($0.goodShare * 100) })
        }
    }

    private func lane(_ metric: AirMetric) -> some View {
        let count = history.metrics.count
        return TimelineChart(
            model: model, lane: history.metrics.firstIndex(of: metric) ?? 0, height: count == 1 ? 240 : count == 2 ? 160 : 130, showsTimes: metric == history.metrics.last
        ) { viewport, _ in
            AirDrawing(points: history.levels.points(metric, in: viewport), metric: metric, selection: model.selection)
        }
        .accessibilityElement()
        .accessibilityLabel("\(metric.name) timeline, \(model.shown.title)")
        .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
    }

    private func figure(_ name: String, _ value: String?) -> some View {
        VStack(spacing: 4) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "–").font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var selectedTime: String? {
        guard let time = shownSelection, let point = history.point(history.metrics[0], at: time, in: model.shown) else { return nil }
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

/// A view of its own, because an open menu that is built anew for every loaded week misses taps.
private struct AirChoice: View {
    let history: AirHistoryModel

    var body: some View {
        Menu {
            ForEach(AirMetric.allCases, id: \.self) { metric in
                Toggle(metric.name, isOn: Binding { history.metrics.contains(metric) } set: { history.show(metric, $0) })
            }
        } label: {
            Label("Values", systemImage: "chart.xyaxis.line").font(.subheadline)
        }
        .menuActionDismissBehavior(.disabled)
        .accessibilityHint("Shows one or more values below each other")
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
