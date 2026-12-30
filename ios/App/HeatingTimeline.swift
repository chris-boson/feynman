import FeynmanCore
import SwiftUI

enum HeatingSubject: CaseIterable {
    case oil, rod, water, heat

    var unit: String {
        switch self {
        case .oil: "litres"
        case .rod, .heat: "kWh"
        case .water: "hours"
        }
    }

    var name: String {
        switch self {
        case .oil: "Oil"
        case .rod: "Heating rod"
        case .water: "Water"
        case .heat: "Heat"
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
        case .heat:
            let highest = (heatBars(viewport).map(\.totalWh).max() ?? 0) / 1000
            return TimelineScale(unit: unit, range: 0...ChartScale.fitting(max(highest, 1)).top)
        case .water:
            if detail.isPower { return TimelineScale(unit: "water", range: 0...80) }
            let highest = rod.history.bars(detail, in: viewport).map { $0.hours.values.reduce(0, +) }.max() ?? 0
            return TimelineScale(unit: unit, range: 0...ChartScale.fitting(max(highest, 1)).top)
        }
    }

    func place(at time: Double, in viewport: Viewport) -> Double? {
        if subject == .oil { return oilBar(at: time, in: viewport).map { ($0.start + $0.end) / 2 } }
        if subject == .heat { return heatBar(at: time, in: viewport).map { ($0.start + $0.end) / 2 } }
        if subject == .water, detail(viewport).isPower { return rod.history.water(at: time)?.time }
        return rodBar(at: time, in: viewport)?.middle
    }

    func oilBar(at time: Double, in viewport: Viewport) -> OilBar? {
        oil.history.bars(detail(viewport), in: viewport).first { ($0.start..<$0.end).contains(time) }
    }

    func heatBars(_ viewport: Viewport) -> [HeatBar] { HeatBar.bars(detail(viewport), in: viewport, oil: oil.history, rod: rod.history) }

    func heatBar(at time: Double, in viewport: Viewport) -> HeatBar? { heatBars(viewport).first { ($0.start..<$0.end).contains(time) } }

    func rodBar(at time: Double, in viewport: Viewport) -> RodBar? {
        rod.history.bars(detail(viewport), in: viewport).first { ($0.start..<$0.end).contains(time) }
    }

    func detail(_ viewport: Viewport) -> Detail {
        let detail = Detail(span: viewport.span)
        guard detail.isPower else { return detail }
        // Oil readings are days apart, and the rod's values an hour.
        return subject == .oil || subject == .heat ? .days : .hours
    }
}

struct HeatingTimelineView: View {
    let oil: OilModel
    let rod: RodModel
    @State private var content: HeatingTimeline
    @ScaledMetric(relativeTo: .caption) private var legendWidth = 140.0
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
                    ForEach(HeatingSubject.allCases, id: \.self) { Text($0 == .rod ? "Rod" : $0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                figures
                // Several sources need a second line, and the chart must not move when they appear.
                Text(selected ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(content.subject == .water || content.subject == .heat ? 2 : 1, reservesSpace: true).minimumScaleFactor(0.7)
                chart
                if content.subject == .water { sources }
                if content.subject == .heat { heatSources }
                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
            }
            .card()
            .sensoryFeedback(.selection, trigger: model.selection)
        }
        .onAppear { model.refresh() }
        .onChange(of: rod.revision, initial: true) { oil.spread(by: rod.history) }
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

    /// Which color is which, and for how long in the visible stretch.
    private var sources: some View {
        let hours = rod.history.sum(from: model.shown.start, to: model.shown.end).hours
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: legendWidth), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(HeatSource.allCases, id: \.self) { legend($0, Format.hours(hours[$0] ?? 0)) }
        }
    }

    private var heatSources: some View {
        let heat = HeatBar(from: model.shown.start, to: model.shown.end, oil: oil.history, rod: rod.history)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: legendWidth), alignment: .leading)], alignment: .leading, spacing: 6) {
            legend(.burner, Format.energy(heat.burnerWh))
            legend(.rod, Format.energy(heat.rodWh))
            legend(.panels, "not known")
        }
    }

    private func legend(_ source: HeatSource, _ value: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(source.color).frame(width: 10, height: 10)
            Text(source.name).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private var chart: some View {
        TimelineChart(model: model) { viewport, range in
            let detail = content.detail(viewport), isLine = content.subject == .water && detail.isPower
            return HeatingDrawing(
                unit: isLine ? "°C" : content.subject.unit, bars: isLine ? [] : bars(detail, viewport), water: isLine ? rod.history.water(in: viewport) : [],
                step: isLine ? 20 : ChartScale.fitting(range.upperBound * 0.999).step, selection: model.selection
            )
        }
        .accessibilityElement()
        .accessibilityLabel("\(content.subject.name) timeline, \(model.shown.title)")
        .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
    }

    private func bars(_ detail: Detail, _ viewport: Viewport) -> [HeatingDrawing.Bar] {
        switch content.subject {
        case .oil: oil.history.bars(detail, in: viewport).map { .init(start: $0.start, end: $0.end, parts: [($0.litres, .oil)]) }
        case .rod: rod.history.bars(detail, in: viewport).map { .init(start: $0.start, end: $0.end, parts: [(($0.wattHours ?? 0) / 1000, HeatSource.rod.color)]) }
        case .heat: content.heatBars(viewport).map {
            .init(start: $0.start, end: $0.end, parts: [(($0.burnerWh ?? 0) / 1000, HeatSource.burner.color), (($0.rodWh ?? 0) / 1000, HeatSource.rod.color)])
        }
        case .water: rod.history.bars(detail, in: viewport).map { bar in
            .init(start: bar.start, end: bar.end, parts: HeatSource.allCases.compactMap { source in bar.hours[source].map { ($0, source.color) } })
        }
        }
    }

    private var selected: String? {
        guard let time = model.selection, time >= model.shown.start, time <= model.shown.end else { return nil }
        let detail = content.detail(model.shown)
        if content.subject == .oil {
            guard let bar = content.oilBar(at: time, in: model.shown) else { return nil }
            return "\(detail.title(bar.day)): \(bar.litres < 9.95 ? String(format: "%.1f l", bar.litres) : Format.litres(bar.litres))"
        }
        if content.subject == .heat {
            guard let bar = content.heatBar(at: time, in: model.shown) else { return nil }
            return "\(detail.title(bar.day)): burner \(Format.energy(bar.burnerWh)), heating rod \(Format.energy(bar.rodWh))"
        }
        if content.subject == .water, detail.isPower {
            guard let water = rod.history.water(at: time) else { return nil }
            let heated = water.source.map { ", heated by \($0.inSentence)" } ?? ""
            return "\(Date(timeIntervalSince1970: time).text(.dateTime.weekday().day().month().hour().minute())): \(Format.temperature(water.degrees))\(heated)"
        }
        guard let bar = content.rodBar(at: time, in: model.shown) else { return nil }
        let title = detail == .hours ? Date(timeIntervalSince1970: bar.start).text(.dateTime.weekday().day().month().hour().minute()) : detail.title(bar.day)
        if content.subject == .rod { return "\(title): \(energy(bar.wattHours))" }
        let heated = HeatSource.allCases.compactMap { source in bar.hours[source].map { "\(source.name.lowercased()) \(Format.hours($0))" } }
        return "\(title): \(Format.temperature(bar.waterC)), \(heated.isEmpty ? "not heated" : heated.joined(separator: ", "))"
    }

    /// An hour can have a visible bar that would round to nothing.
    private func energy(_ wattHours: Double?) -> String {
        guard let wattHours, wattHours > 0, wattHours < 100 else { return Format.energy(wattHours) }
        return "\(Int(wattHours.rounded())) Wh"
    }

    private var note: String {
        if content.subject == .oil {
            return "Between two readings, single days are estimated: from the burner's hours where they're known, otherwise evenly."
        }
        if content.subject == .heat {
            return "Burner: rooms and hot water, up to the last oil reading. Estimated with 10 kWh per litre and 85 % efficiency."
        }
        if !rod.hasToken { return "For \(rod.history.first == nil ? "the heating rod's past" : "newer and older") values, enter the rod's my-PV token in the settings." }
        if let error = rod.error { return error }
        if rod.isLoading { return "Loading older values…" }
        return content.subject == .water ? "Estimated from how the water warms up. Solar panels count only while the rod is off." : "Values from my-PV's cloud, up to an hour old."
    }
}

private struct HeatingDrawing: TimelineDrawing {
    struct Bar {
        let start: Double
        let end: Double
        /// From bottom to top.
        let parts: [(value: Double, color: Color)]
    }

    let unit: String
    let bars: [Bar]
    let water: [RodHistory.Water?]
    let step: Double
    let selection: Double?
    var trailingLabels: [String] { [] }

    func draw(_ context: GraphicsContext, _ plot: TimelinePlot) {
        for bar in bars { draw(bar, context, plot) }
        drawWater(context, plot)
    }

    private func draw(_ bar: Bar, _ context: GraphicsContext, _ plot: TimelinePlot) {
        let left = plot.x(bar.start), width = plot.x(bar.end) - left
        let isFaded = selection.map { !(bar.start..<bar.end).contains($0) } ?? false
        var sum = 0.0
        for part in bar.parts where part.value > 0 {
            let bottom = plot.y(sum), top = plot.y(sum + part.value)
            // A small gap keeps neighbors apart without their colors.
            let gap: CGFloat = sum > 0 && bottom - top > 2 ? 1 : 0
            context.fill(
                Path(CGRect(x: left + width * 0.15, y: top, width: width * 0.7, height: bottom - top - gap)), with: .color(part.color.opacity(isFaded ? 0.35 : 1))
            )
            sum += part.value
        }
    }

    private func drawWater(_ context: GraphicsContext, _ plot: TimelinePlot) {
        // One path for each color, because hundreds of short ones would take too long.
        var paths: [HeatSource?: Path] = [:]
        var last: HeatSource??
        for (before, now) in zip(water, water.dropFirst()) {
            guard let before, let now else { last = nil; continue }
            if last != .some(now.source) { paths[now.source, default: Path()].move(to: CGPoint(x: plot.x(before.time), y: plot.y(before.degrees))) }
            paths[now.source, default: Path()].addLine(to: CGPoint(x: plot.x(now.time), y: plot.y(now.degrees)))
            last = .some(now.source)
        }
        let order: [HeatSource?] = [nil] + HeatSource.allCases.map(Optional.some)
        for source in order {
            guard let path = paths[source] else { continue }
            context.stroke(path, with: .color(source?.color ?? .secondary.opacity(0.6)), style: StrokeStyle(lineWidth: source == nil ? 1.5 : 3, lineCap: .round, lineJoin: .round))
        }
        if !water.isEmpty, let selection {
            var rule = Path()
            rule.move(to: CGPoint(x: plot.x(selection), y: plot.area.minY))
            rule.addLine(to: CGPoint(x: plot.x(selection), y: plot.area.maxY))
            context.stroke(rule, with: .color(.primary.opacity(0.6)), lineWidth: 1)
        }
    }
}

private extension HeatSource {
    var name: String {
        switch self {
        case .burner: "Burner"
        case .rod: "Heating rod"
        case .panels: "Solar panels"
        case .unknown: "Unclear"
        }
    }

    var inSentence: String { self == .unknown ? "something else" : "the \(name.lowercased())" }

    var color: Color {
        switch self {
        case .burner: .oil
        case .rod: .discharging
        case .panels: .solarHeat
        case .unknown: .grid
        }
    }
}
