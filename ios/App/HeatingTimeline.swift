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
    @ObservationIgnored let energy: HistoryModel
    var subject = HeatingSubject.oil

    init(_ oil: OilModel, _ rod: RodModel, _ energy: HistoryModel) {
        self.oil = oil
        self.rod = rod
        self.energy = energy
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
            let highest = rod.history.bars(detail, in: viewport).map { $0.hours.values.reduce(0, +) }.max() ?? 0
            return TimelineScale(unit: unit, ranges: [0...100, 0...ChartScale.fitting(max(highest, 1)).top])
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

    func heatBars(_ viewport: Viewport) -> [HeatBar] { HeatBar.bars(detail(viewport), in: viewport, oil: oil.history, rod: rod.history, panels: energy.panels) }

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
    let energy: HistoryModel
    @State private var content: HeatingTimeline
    @ScaledMetric(relativeTo: .caption) private var legendWidth = 140.0
    @State private var model: TimelineModel

    init(oil: OilModel, rod: RodModel, energy: HistoryModel) {
        self.oil = oil
        self.rod = rod
        self.energy = energy
        let content = HeatingTimeline(oil, rod, energy)
        _content = State(initialValue: content)
        _model = State(initialValue: TimelineModel(content, span: .year))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TimelineHeader(title: "History", model: model)
            TimelineNavigation(model: model).card().pinnedToTop()
            VStack(alignment: .leading, spacing: 12) {
                Picker("Show", selection: Bindable(content).subject) {
                    ForEach(HeatingSubject.allCases, id: \.self) { Text($0 == .rod ? "Rod" : $0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                figures
                // Several sources need a second line, and the chart must not move when they appear.
                Text(selected ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(content.subject == .water || content.subject == .heat ? 2 : 1, reservesSpace: true).minimumScaleFactor(0.7)
                if content.subject == .water {
                    temperature
                    Text("Hours of heating").font(.subheadline.weight(.semibold))
                    chart(lane: 1, height: 140)
                    sources
                } else {
                    chart(lane: 0, height: 240)
                }
                if content.subject == .heat { heatSources }
                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2...)
            }
            .card()
            .sensoryFeedback(.selection, trigger: model.selection)
        }
        .pinsInside()
        .onAppear { model.refresh() }
        .onChange(of: rod.revision, initial: true) { oil.spread(by: rod.history) }
        .background { TimelineRefresher(model: model, revision: { oil.revision + rod.revision + energy.revision }) }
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
        let heat = HeatBar(from: model.shown.start, to: model.shown.end, oil: oil.history, rod: rod.history, panels: energy.panels)
        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: legendWidth), alignment: .leading)], alignment: .leading, spacing: 6) {
                legend(.burner, Format.energy(heat.burnerWh))
                legend(.rod, Format.energy(heat.rodWh))
            }
            // Too long for half the width.
            legend(.panels, heat.panels.map { "about \(Format.energy($0.middle))" } ?? "–")
            Text(heat.panels.map { "Solar panels: a rough estimate, probably between \(Format.energy($0.low)) and \(Format.energy($0.high))." } ?? "Solar panels: an estimate is only possible for whole days with solar power values.")
                .font(.caption).monospacedDigit().lineLimit(2, reservesSpace: true).minimumScaleFactor(0.8)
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

    private var temperature: some View {
        TimelineChart(model: model) { viewport, _ in
            let detail = content.detail(viewport)
            return WaterDrawing(
                readings: detail.isPower ? rod.history.water(in: viewport) : [], means: detail.isPower ? [] : rod.history.bars(detail, in: viewport),
                selection: model.selection
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Water temperature timeline, \(model.shown.title)")
        .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
    }

    private func chart(lane: Int, height: CGFloat) -> some View {
        TimelineChart(model: model, lane: lane, height: height) { viewport, range in
            HeatingDrawing(
                unit: content.subject.unit, bars: bars(content.detail(viewport), viewport),
                step: ChartScale.fitting(range.upperBound * 0.999).step, selection: model.selection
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
            .init(start: $0.start, end: $0.end, parts: [(($0.burnerWh ?? 0) / 1000, HeatSource.burner.color), (($0.rodWh ?? 0) / 1000, HeatSource.rod.color), (($0.panels?.middle ?? 0) / 1000, HeatSource.panels.color)])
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
            return "\(detail.title(bar.day)): burner \(Format.energy(bar.burnerWh)), heating rod \(Format.energy(bar.rodWh)), solar panels about \(Format.energy(bar.panels?.middle))"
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
        let range = bar.waterRange.map { " (\(Format.temperature($0.lowerBound)) to \(Format.temperature($0.upperBound)))" } ?? ""
        return "\(title): \(Format.temperature(bar.waterC))\(range), \(heated.isEmpty ? "not heated" : heated.joined(separator: ", "))"
    }

    /// An hour can have a visible bar that would round to nothing.
    private func energy(_ wattHours: Double?) -> String {
        guard let wattHours, wattHours > 0, wattHours < 100 else { return Format.energy(wattHours) }
        return "\(Int(wattHours.rounded())) Wh"
    }

    private var origin: String {
        guard let last = rod.measuredUntil else { return "Read whenever this iPhone is at home." }
        return "Until \(last.date.formatted(date: .abbreviated, time: .omitted)) from my-PV, later only what this iPhone read at home."
    }

    private var note: String {
        if content.subject == .oil {
            return "Between readings, days are estimated from the burner's hours where known, otherwise evenly."
        }
        if content.subject == .heat {
            return "Burner: rooms and hot water, up to the last oil reading. Estimated with 10 kWh per litre and 85 % efficiency. Solar panels: estimated from each day's solar power, so single days are only rough."
        }
        if content.subject == .water {
            return "What heated the water is estimated from how it warms up. Solar panels count only while the rod is off. \(origin)"
        }
        return origin
    }
}

/// The line is colored by what heated the water. From further away, it is the mean, over a band from the coldest to the warmest reading.
private struct WaterDrawing: SteppedDrawing {
    let readings: [RodHistory.Water?]
    let means: [RodBar]
    let selection: Double?
    let unit = "°C", step = 20.0
    var trailingLabels: [String] { [] }

    func draw(_ context: GraphicsContext, _ plot: TimelinePlot) {
        drawMeans(context, plot)
        drawReadings(context, plot)
        if let selection {
            var rule = Path()
            rule.move(to: CGPoint(x: plot.x(selection), y: plot.area.minY))
            rule.addLine(to: CGPoint(x: plot.x(selection), y: plot.area.maxY))
            context.stroke(rule, with: .color(.primary.opacity(0.6)), lineWidth: 1)
        }
    }

    private func drawMeans(_ context: GraphicsContext, _ plot: TimelinePlot) {
        for run in means.split(whereSeparator: { $0.waterC == nil || $0.waterRange == nil }) {
            func points(_ value: (RodBar) -> Double) -> [CGPoint] { run.map { CGPoint(x: plot.x($0.middle), y: plot.y(value($0))) } }
            var band = Path(), line = Path()
            band.addLines(points { $0.waterRange!.upperBound } + points { $0.waterRange!.lowerBound }.reversed())
            band.closeSubpath()
            line.addLines(points { $0.waterC! })
            context.fill(band, with: .color(.secondary.opacity(0.25)))
            context.stroke(line, with: .color(.primary), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }

    private func drawReadings(_ context: GraphicsContext, _ plot: TimelinePlot) {
        // One path for each color, because hundreds of short ones would take too long.
        var paths: [HeatSource?: Path] = [:]
        var last: HeatSource??
        for (before, now) in zip(readings, readings.dropFirst()) {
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
    }
}

private struct HeatingDrawing: SteppedDrawing {
    struct Bar {
        let start: Double
        let end: Double
        /// From bottom to top.
        let parts: [(value: Double, color: Color)]
    }

    let unit: String
    let bars: [Bar]
    let step: Double
    let selection: Double?
    var trailingLabels: [String] { [] }

    func draw(_ context: GraphicsContext, _ plot: TimelinePlot) {
        for bar in bars { draw(bar, context, plot) }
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
        case .rod: .rod
        case .panels: .solarHeat
        case .unknown: .grid
        }
    }
}
