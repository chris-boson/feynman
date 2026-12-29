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
        .onChange(of: history.metric) {
            model.selection = nil
            model.refresh()
        }
    }

    private var chart: some View {
        let metric = history.metric
        let summary = history.levels.summary(metric, in: model.shown)
        return VStack(spacing: 14) {
            HStack {
                Text(metric.name).font(.headline)
                Spacer()
                Picker("Value", selection: Bindable(history).metric) {
                    ForEach(AirMetric.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            HStack(alignment: .top) {
                figure("Average", summary.map { metric.text($0.mean) })
                figure("Lowest", summary.map { metric.text($0.low) })
                figure("Highest", summary.map { metric.text($0.high) })
                figure("Good", summary.map { Format.percent($0.goodShare * 100) })
            }
            Text(selected ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            TimelineChart(model: model) { viewport, range in
                AirDrawing(
                    points: history.levels.points(metric, in: viewport), metric: metric,
                    step: metric.scale(range.lowerBound, range.upperBound).step, selection: model.selection
                )
            }
            .accessibilityElement()
            .accessibilityLabel("\(metric.name) timeline, \(model.shown.title)")
            .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
        }
        .sensoryFeedback(.selection, trigger: model.selection)
    }

    private func figure(_ name: String, _ value: String?) -> some View {
        VStack(spacing: 4) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "–").font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var selected: String? {
        guard let time = model.selection, time >= model.shown.start, time <= model.shown.end,
              let point = history.point(at: time, in: model.shown) else { return nil }
        let date = Date(timeIntervalSince1970: point.time)
        let isDay = model.shown.span > 16 * 86400, isWeek = model.shown.span > 400 * 86400
        let title = isWeek ? "Week around \(date.text(.dateTime.day().month().year()))"
            : date.text(isDay ? .dateTime.weekday().day().month().year() : .dateTime.weekday().day().month().hour().minute())
        guard let mean = point.mean else { return "\(title): no value" }
        let range = point.high > point.low ? " (\(history.metric.text(point.low)) to \(history.metric.text(point.high)))" : ""
        return "\(title): \(history.metric.text(mean))\(range)"
    }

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
    let step: Double
    let selection: Double?

    var unit: String { metric.unit }
    var trailingLabels: [String] { [] }

    func draw(_ context: GraphicsContext, _ plot: TimelinePlot) {
        for limit in metric.limits where plot.range.contains(limit.value) {
            context.stroke(
                Path { path in
                    path.move(to: CGPoint(x: plot.area.minX, y: plot.y(limit.value)))
                    path.addLine(to: CGPoint(x: plot.area.maxX, y: plot.y(limit.value)))
                },
                with: .color(limit.rating.color.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
        }
        for run in points.split(whereSeparator: { $0.mean == nil }) {
            var band = Path()
            band.addLines(run.map { CGPoint(x: plot.x($0.time), y: plot.y($0.high)) } + run.reversed().map { CGPoint(x: plot.x($0.time), y: plot.y($0.low)) })
            band.closeSubpath()
            context.fill(band, with: .color(.discharging.opacity(0.25)))
            var line = Path()
            line.addLines(run.map { CGPoint(x: plot.x($0.time), y: plot.y($0.mean!)) })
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
