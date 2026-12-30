import FeynmanCore
import SwiftUI

enum HeatingSubject: CaseIterable {
    case oil, rod, water

    var name: String {
        switch self {
        case .oil: "Oil"
        case .rod: "Heating rod"
        case .water: "Water"
        }
    }
}

/// Oil, the heating rod and the hot water over the same time.
@MainActor @Observable
final class HeatingTimeline: TimelineContent {
    @ObservationIgnored let oil: OilModel
    @ObservationIgnored let rod: RodModel
    var subject = HeatingSubject.oil

    init(_ oil: OilModel, _ rod: RodModel) {
        self.oil = oil
        self.rod = rod
    }

    var available: ClosedRange<LocalDay> {
        let today = LocalDay(.now)
        return min(oil.history.first ?? today, rod.history.first ?? today, today)...today
    }

    func prepare(_ viewport: Viewport) {}

    func scale(_ viewport: Viewport) -> TimelineScale {
        let detail = detail(viewport), unit = "\(subject) \(detail)"
        switch subject {
        case .oil:
            let highest = oil.history.bars(detail, in: viewport).map(\.litres).max() ?? 0
            return TimelineScale(unit: unit, range: 0...ChartScale.fitting(max(highest, 1)).top)
        case .rod:
            let highest = (rod.history.bars(detail, in: viewport).compactMap(\.wattHours).max() ?? 0) / 1000
            return TimelineScale(unit: unit, range: 0...ChartScale.fitting(max(highest, 0.5)).top)
        case .water:
            return TimelineScale(unit: "water", range: 0...80)
        }
    }

    func place(at time: Double, in viewport: Viewport) -> Double? {
        if subject == .oil { return oilBar(at: time, in: viewport).map { ($0.start + $0.end) / 2 } }
        return rodBar(at: time, in: viewport)?.middle
    }

    func oilBar(at time: Double, in viewport: Viewport) -> OilBar? {
        oil.history.bars(detail(viewport), in: viewport).first { ($0.start..<$0.end).contains(time) }
    }

    func rodBar(at time: Double, in viewport: Viewport) -> RodBar? {
        rod.history.bars(detail(viewport), in: viewport).first { ($0.start..<$0.end).contains(time) }
    }

    func detail(_ viewport: Viewport) -> Detail {
        let detail = Detail(span: viewport.span)
        guard detail.isPower else { return detail }
        // Oil readings are days apart, and the rod's values an hour.
        return subject == .oil ? .days : .hours
    }
}

struct HeatingTimelineView: View {
    let oil: OilModel
    let rod: RodModel
    @State private var content: HeatingTimeline
    @State private var model: TimelineModel

    init(oil: OilModel, rod: RodModel) {
        self.oil = oil
        self.rod = rod
        let content = HeatingTimeline(oil, rod)
        _content = State(initialValue: content)
        _model = State(initialValue: TimelineModel(content, span: .year))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("History").font(.title2.bold())
            TimelineNavigation(model: model).card()
            VStack(alignment: .leading, spacing: 12) {
                Picker("Show", selection: Bindable(content).subject) {
                    ForEach(HeatingSubject.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                figures
                Text(selected ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                chart
                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
            }
            .card()
            .sensoryFeedback(.selection, trigger: model.selection)
        }
        .onAppear { model.refresh() }
        .background { TimelineRefresher(model: model, revision: { oil.revision + rod.revision }) }
        .onChange(of: content.subject) {
            model.selection = nil
            model.refresh()
        }
    }

    private var figures: some View {
        let start = model.shown.start, end = model.shown.end
        let sum = rod.history.sum(from: start, to: end)
        return HStack(alignment: .top, spacing: 0) {
            figure("Oil", Format.litres(oil.history.used(from: start, to: end)))
            Divider()
            figure("Heating rod", Format.energy(sum.wattHours))
            Divider()
            figure("Water, average", Format.temperature(sum.waterC))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func figure(_ name: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var chart: some View {
        TimelineChart(model: model) { viewport, range in
            HeatingDrawing(
                subject: content.subject,
                bars: content.subject == .oil
                    ? oil.history.bars(content.detail(viewport), in: viewport).map { .init(start: $0.start, end: $0.end, value: $0.litres) }
                    : rod.history.bars(content.detail(viewport), in: viewport).map {
                        .init(start: $0.start, end: $0.end, value: content.subject == .rod ? $0.wattHours.map { $0 / 1000 } : $0.waterC)
                    },
                step: content.subject == .water ? 20 : ChartScale.fitting(range.upperBound * 0.999).step, selection: model.selection
            )
        }
        .accessibilityElement()
        .accessibilityLabel("\(content.subject.name) timeline, \(model.shown.title)")
        .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
    }

    private var selected: String? {
        guard let time = model.selection, time >= model.shown.start, time <= model.shown.end else { return nil }
        let detail = content.detail(model.shown)
        if content.subject == .oil {
            guard let bar = content.oilBar(at: time, in: model.shown) else { return nil }
            return "\(detail.title(bar.day)): \(bar.litres < 9.95 ? String(format: "%.1f l", bar.litres) : Format.litres(bar.litres))"
        }
        guard let bar = content.rodBar(at: time, in: model.shown) else { return nil }
        let title = detail == .hours ? Date(timeIntervalSince1970: bar.start).text(.dateTime.weekday().day().month().hour().minute()) : detail.title(bar.day)
        return "\(title): \(content.subject == .rod ? energy(bar.wattHours) : Format.temperature(bar.waterC))"
    }

    /// An hour can have a visible bar that would round to nothing.
    private func energy(_ wattHours: Double?) -> String {
        guard let wattHours, wattHours > 0, wattHours < 100 else { return Format.energy(wattHours) }
        return "\(Int(wattHours.rounded())) Wh"
    }

    private var note: String {
        if content.subject == .oil { return "Spread evenly between two readings, so single days are only an average." }
        if !rod.hasToken { return "For the heating rod's past values, enter its my-PV token in the settings." }
        if let error = rod.error { return error }
        return rod.isLoading ? "Loading older values…" : "Values from my-PV's cloud, up to an hour old."
    }
}

private struct HeatingDrawing: TimelineDrawing {
    struct Bar {
        let start: Double
        let end: Double
        let value: Double?
    }

    let subject: HeatingSubject
    let bars: [Bar]
    let step: Double
    let selection: Double?

    var unit: String {
        switch subject {
        case .oil: "litres"
        case .rod: "kWh"
        case .water: "°C"
        }
    }
    var trailingLabels: [String] { [] }

    func draw(_ context: GraphicsContext, _ plot: TimelinePlot) {
        if subject == .water { drawLine(context, plot) } else { drawBars(context, plot) }
    }

    private func drawBars(_ context: GraphicsContext, _ plot: TimelinePlot) {
        for bar in bars {
            guard let value = bar.value else { continue }
            let left = plot.x(bar.start), width = plot.x(bar.end) - left, top = plot.y(value)
            let isFaded = selection.map { !(bar.start..<bar.end).contains($0) } ?? false
            let rect = CGRect(x: left + width * 0.15, y: top, width: width * 0.7, height: plot.area.maxY - top)
            context.fill(Path(rect), with: .color((subject == .oil ? Color.oil : .direct).opacity(isFaded ? 0.35 : 1)))
        }
    }

    private func drawLine(_ context: GraphicsContext, _ plot: TimelinePlot) {
        for run in bars.split(whereSeparator: { $0.value == nil }) {
            var path = Path()
            path.addLines(run.map { CGPoint(x: plot.x(($0.start + $0.end) / 2), y: plot.y($0.value!)) })
            context.stroke(path, with: .color(.level), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        if let selection {
            var rule = Path()
            rule.move(to: CGPoint(x: plot.x(selection), y: plot.area.minY))
            rule.addLine(to: CGPoint(x: plot.x(selection), y: plot.area.maxY))
            context.stroke(rule, with: .color(.primary.opacity(0.6)), lineWidth: 1)
        }
    }
}
