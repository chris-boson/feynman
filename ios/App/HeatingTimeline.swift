import FeynmanCore
import SwiftUI

/// The graphs below each other.
enum HeatingLane: Int, CaseIterable {
    case water, heat, rod, oil

    var name: String {
        switch self {
        case .water: "Water temperature"
        case .heat: "Heat"
        case .rod: "Heating rod"
        case .oil: "Oil"
        }
    }

    func unit(_ detail: Detail) -> String {
        switch self {
        case .water: "°C"
        // The energy of an hour is its mean power.
        case .rod: detail.isPower ? "kW" : "kWh"
        case .heat: detail.isPower ? "kW" : "kWh"
        case .oil: "litres"
        }
    }
}

/// The hot water, what heated it, the heating rod and the oil over the same time.
@MainActor @Observable
final class HeatingTimeline: TimelineContent {
    @ObservationIgnored let oil: OilModel
    @ObservationIgnored let rod: RodModel
    @ObservationIgnored let energy: HistoryModel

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
        let detail = detail(viewport)
        let heat = (heatBars(viewport).map(\.totalWh).max() ?? 0) / 1000
        let power = (rod.history.bars(detail, in: viewport).compactMap(\.allWattHours).max() ?? 0) / 1000
        let litres = oil.history.bars(detail, in: viewport).map(\.litres).max() ?? 0
        return TimelineScale(unit: "\(detail)", ranges: [
            0...100, 0...ChartScale.fitting(max(heat, 1)).top, 0...ChartScale.fitting(max(power, 0.5)).top, 0...ChartScale.fitting(max(litres, 1)).top,
        ])
    }

    func place(at time: Double, in viewport: Viewport) -> Double? {
        if detail(viewport).isPower, let water = rod.history.water(at: time) { return water.time }
        return rodBar(at: time, in: viewport)?.middle ?? oilBar(at: time, in: viewport).map { ($0.start + $0.end) / 2 }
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
        return detail.isPower ? .hours : detail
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
            Text("History").font(.title2.bold())
            TimelineNavigation(model: model).card().pinnedToTop()
            VStack(alignment: .leading, spacing: 12) {
                figures
                Text(moment ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                header(.water)
                temperature
                header(.heat)
                chart(.heat, height: 190)
                heatSources
                header(.rod)
                chart(.rod, height: 140)
                header(.oil)
                chart(.oil, height: 140)
                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2...)
            }
            .card()
            .sensoryFeedback(.selection, trigger: model.selection)
            HeatingSavingsCard(oil: oil, rod: rod, energy: energy, model: model)
        }
        .pinsInside()
        .onAppear { model.refresh() }
        .onChange(of: rod.revision, initial: true) { oil.spread(by: rod.history) }
        .background { TimelineRefresher(model: model, revision: { oil.revision + rod.revision + energy.revision }) }
    }

    /// The selected value beside the name, because the graphs don't fit on one screen with a common line.
    private func header(_ lane: HeatingLane) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(lane.name).font(.subheadline.weight(.semibold))
            // The graph must not move when a value appears or shrinks to fit.
            ZStack(alignment: .leading) {
                Text(" ").font(.caption).accessibilityHidden(true)
                Text(value(lane) ?? " ").font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            }
            if let origin = origin(lane) {
                ZStack(alignment: .topLeading) {
                    Text(" \n ").font(.caption2).accessibilityHidden(true)
                    Text(origin).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(2).minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.top, lane == .water ? 0 : 8)
        .accessibilityElement(children: .combine)
    }

    private var figures: some View {
        let start = model.shown.start, end = model.shown.end
        let sum = rod.history.sum(from: start, to: end), burnt = oil.history.bar(from: start, to: end)
        return HStack(alignment: .top, spacing: 0) {
            figure("Oil", (burnt?.isEstimated ?? false ? "~ " : "") + Format.litres(burnt?.litres))
            Divider()
            figure("Heating rod", (isMostlyMeasured(sum) ? "" : "~ ") + Format.energy(sum.allWattHours))
            Divider()
            figure("Water, average", Format.temperature(sum.waterC))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func isMostlyMeasured(_ rod: RodBar) -> Bool { rod.estimatedWattHours <= 0.02 * (rod.allWattHours ?? 0) }

    private func figure(_ name: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Which color is which, and how much heat in the visible stretch.
    private var heatSources: some View {
        let heat = HeatBar(from: model.shown.start, to: model.shown.end, oil: oil.history, rod: rod.history, panels: energy.panels)
        let rodBar = rod.history.sum(from: model.shown.start, to: model.shown.end), rodRange = rodBar.estimatedRange
        let rodEnergy = (isMostlyMeasured(rodBar) ? "" : "~ ") + Format.energy(rodBar.allWattHours)
        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: legendWidth), alignment: .leading)], alignment: .leading, spacing: 6) {
                legend(.burner, (heat.isBurnerEstimated ? "~ " : "") + Format.energy(heat.burnerWh))
                legend(.rod, rodEnergy)
            }
            // Too long for half the width.
            legend(.panels, heat.panels.map { "~ \(Format.energy($0.middle))" } ?? "–")
            Text((heat.panels.map { "Solar panels: a rough estimate, probably between \(Format.energy($0.low)) and \(Format.energy($0.high))." } ?? "Solar panels: no estimate for this time.")
                + (isMostlyMeasured(rodBar) ? "" : " Heating rod: \(Format.energy(rodBar.estimatedWattHours)) weren't measured, probably \(Format.energy(rodRange.lowerBound)) to \(Format.energy(rodRange.upperBound))."))
                .font(.caption).monospacedDigit().lineLimit(3, reservesSpace: true).minimumScaleFactor(0.8)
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

    private func chart(_ lane: HeatingLane, height: CGFloat) -> some View {
        TimelineChart(model: model, lane: lane.rawValue, height: height) { viewport, range in
            let detail = content.detail(viewport)
            return HeatingDrawing(
                unit: lane.unit(detail), bars: bars(lane, detail, viewport),
                step: ChartScale.fitting(range.upperBound * 0.999).step, selection: model.selection
            )
        }
        .accessibilityElement()
        .accessibilityLabel("\(lane.name) timeline, \(model.shown.title)")
        .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
    }

    private static func estimated(_ source: HeatSource) -> Color { source.color.opacity(0.5) }

    private func bars(_ lane: HeatingLane, _ detail: Detail, _ viewport: Viewport) -> [HeatingDrawing.Bar] {
        switch lane {
        case .water: []
        case .heat: content.heatBars(viewport).map {
            .init(start: $0.start, end: $0.end, parts: [((($0.burnerWh ?? 0) - $0.estimatedBurnerWh) / 1000, HeatSource.burner.color), ($0.estimatedBurnerWh / 1000, Self.estimated(.burner)), (($0.rodWh ?? 0) / 1000, HeatSource.rod.color), ($0.estimatedRodWh / 1000, Self.estimated(.rod)), ((($0.panels?.middle ?? 0) - $0.unseenPanelsWh) / 1000, HeatSource.panels.color), ($0.unseenPanelsWh / 1000, Self.estimated(.panels))])
        }
        case .rod: rod.history.bars(detail, in: viewport).map { .init(start: $0.start, end: $0.end, parts: [(($0.wattHours ?? 0) / 1000, HeatSource.rod.color), ($0.estimatedWattHours / 1000, Self.estimated(.rod))]) }
        case .oil: oil.history.bars(detail, in: viewport).map { .init(start: $0.start, end: $0.end, parts: [($0.litres - $0.estimatedLitres, .oil), ($0.estimatedLitres, .oil.opacity(0.5))]) }
        }
    }

    private var selectedTime: Double? { model.selection.flatMap { (model.shown.start...model.shown.end).contains($0) ? $0 : nil } }

    private var moment: String? {
        guard let time = selectedTime else { return nil }
        let detail = content.detail(model.shown)
        if detail.isPower { return Date(timeIntervalSince1970: time).text(.dateTime.weekday().day().month().hour().minute()) }
        return (content.rodBar(at: time, in: model.shown)?.day ?? content.oilBar(at: time, in: model.shown)?.day).map(detail.title)
    }

    private func value(_ lane: HeatingLane) -> String? {
        guard let time = selectedTime else { return nil }
        // Close up, the bars are whole hours.
        let isHour = content.detail(model.shown).isPower, inHour = isHour ? " in this hour" : ""
        switch lane {
        case .water:
            if isHour {
                return rod.history.water(at: time).map { "\(Format.temperature($0.degrees))\($0.source.map { ", heated by \($0.inSentence)" } ?? "")" }
            }
            return content.rodBar(at: time, in: model.shown).map { bar in
                "\(Format.temperature(bar.waterC))" + (bar.waterRange.map { " (\(Format.temperature($0.lowerBound)) to \(Format.temperature($0.upperBound)))" } ?? "")
            }
        case .heat:
            return content.heatBar(at: time, in: model.shown).map {
                "Burner \($0.isBurnerEstimated ? "about " : "")\(Format.energy($0.burnerWh)), rod \(rodText($0.rodWh, $0.estimatedRodWh))\($0.panels.map { ", panels about \(Format.energy($0.middle))" } ?? "")\(inHour)"
            }
        case .rod:
            return content.rodBar(at: time, in: model.shown).map { bar in
                guard bar.estimatedWattHours > 0.1 * (bar.allWattHours ?? 0) else { return energy(bar.wattHours) + inHour }
                // For a single hour nobody knows how far off it is.
                return "about \(energy(bar.allWattHours))" + (isHour ? inHour : " (\(Format.energy((bar.wattHours ?? 0) + bar.estimatedRange.lowerBound)) to \(Format.energy((bar.wattHours ?? 0) + bar.estimatedRange.upperBound)))")
            }
        case .oil:
            return content.oilBar(at: time, in: model.shown).map {
                ($0.isEstimated ? "about " : "") + ($0.litres < 9.95 ? String(format: "%.1f l", $0.litres) : Format.litres($0.litres))
                    + (isHour || !$0.isEstimated ? inHour : " (\(Format.litres($0.estimatedRange.lowerBound)) to \(Format.litres($0.estimatedRange.upperBound)))")
            }
        }
    }

    /// Where the numbers come from: for the selected bar, or in general.
    private func origin(_ lane: HeatingLane) -> String? {
        switch lane {
        case .water: return nil
        case .heat:
            guard let bar = selectedTime.flatMap({ content.heatBar(at: $0, in: model.shown) }) else {
                return "From the water temperature, the oil meter, the rod's power and the sun. Paler: readings of the water are missing."
            }
            let burner = (bar.burnerWh ?? 0) <= 0 ? "" : bar.estimatedBurnerWh > 0.99 * (bar.burnerWh ?? 0) ? "Burner: estimated, see oil. " : bar.estimatedBurnerWh > 0.1 * (bar.burnerWh ?? 0) ? "Burner: partly estimated, see oil. " : "Burner: seen in the water or on the meter. "
            let rod = bar.estimatedRodWh > 0.1 * (bar.rodWh ?? 0) ? "Rod: estimated. " : bar.rodWh == nil ? "" : "Rod: measured. "
            return burner + rod + (bar.panels.map { (bar.unseenPanelsWh > 0.1 * $0.middle ? "Panels: only from the solar power, " : "Panels: ") + "\(Format.energy($0.low)) to \(Format.energy($0.high))." } ?? "")
        case .rod:
            guard let bar = selectedTime.flatMap({ content.rodBar(at: $0, in: model.shown) }) else { return "Measured. Paler parts are estimated for times without readings." }
            if bar.estimatedWattHours > 0.1 * (bar.allWattHours ?? 0) {
                return (bar.wattHours == nil ? "Not measured. Estimated" : "Not measured all the time. The rest is estimated") + " from the water, the weather and the house's electricity."
            }
            return bar.wattHours == nil ? "No readings." : "Measured."
        case .oil:
            guard let bar = selectedTime.flatMap({ content.oilBar(at: $0, in: model.shown) }) else {
                return "Full color: the meter or the water temperature shows it. Paler: estimated, because readings of the water are missing."
            }
            let isGuessed = bar.estimatedLitres > 0.1 * bar.litres
            if bar.openLitres > 0.1 * bar.litres {
                return (isGuessed ? "Partly without readings of the water, so estimated. " : "From the burner seen in the water temperature. ") + "Your next meter reading corrects the litres."
            }
            guard let around = oil.history.readings(around: bar.start, bar.end), around.litres > bar.litres + 0.5 else {
                return isGuessed ? "From your meter readings; a part is estimated, because readings of the water are missing." : "From your meter readings."
            }
            let days = [around.first, around.last].map { $0.date.text(.dateTime.day().month().year()) }
            return "The meter: \(Format.litres(around.litres)) from \(days[0]) to \(days[1]), " + (isGuessed ? "split by estimates, because readings of the water are missing." : "split by the burner seen in the water temperature.")
        }
    }

    private func rodText(_ measured: Double?, _ estimated: Double) -> String {
        guard estimated > 0.1 * (measured ?? 0), estimated > 0 else { return Format.energy(measured) }
        return "about " + Format.energy((measured ?? 0) + estimated)
    }

    /// An hour can have a visible bar that would round to nothing.
    private func energy(_ wattHours: Double?) -> String {
        guard let wattHours, wattHours > 0, wattHours < 100 else { return Format.energy(wattHours) }
        return "\(Int(wattHours.rounded())) Wh"
    }

    private var origin: String {
        guard let last = rod.measuredUntil else { return "read whenever this iPhone is at home." }
        return "until \(last.date.formatted(date: .abbreviated, time: .omitted)) from my-PV, later only what this iPhone read at home."
    }

    private var note: String {
        "What heated the water is estimated from how its temperature changes. Water that stays hot by itself counts as heated by the burner. "
            + "A line in two colors: the rod ran, and the panels probably helped, judging by the sun, the temperature outside and how warm the tank already was. "
            + "Where readings of the water are missing, a small model that learned from the other years estimates the burner, also from the weather and the house's electricity. "
            + "Burner: rooms and hot water, 10 kWh per litre and 85 % efficiency. Oil between two meter readings is the meter's own sum, split by the burner's hours in the water temperature. Since the last one, those hours and the usual litres for each give the oil, until the next reading corrects it. Paler parts are estimated, because readings of the water are missing. Those of the heating rod don't count in the costs and savings. "
            + "Solar panels: estimated from the solar power of each day and hour, so short stretches are only rough. Temperature and rod: \(origin)"
    }
}

/// The line is colored by what heated the water. From further away, it is the mean, over a band from the coldest to the warmest reading.
private struct WaterDrawing: SteppedDrawing {
    let readings: [RodHistory.Water?]
    let means: [RodBar]
    let selection: Double?
    let unit = "°C", step = 20.0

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
            if source == .rodAndPanels {
                context.stroke(path, with: .color(HeatSource.panels.color), style: StrokeStyle(lineWidth: 3, lineJoin: .round, dash: [5, 5]))
            }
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
        case .rodAndPanels: "Heating rod and solar panels"
        }
    }

    var inSentence: String {
        switch self {
        case .unknown: "something else"
        case .rodAndPanels: "the heating rod and probably the solar panels"
        default: "the \(name.lowercased())"
        }
    }

    var color: Color {
        switch self {
        case .burner: .oil
        case .rod, .rodAndPanels: .rod
        case .panels: .solarHeat
        case .unknown: .grid
        }
    }
}
