import Charts
import FeynmanCore
import SwiftUI

struct StatisticsView: View {
    @State private var energy: EnergyTimeline
    @State private var model: TimelineModel
    @Environment(\.scenePhase) private var scenePhase

    init(history: HistoryModel, span: StatisticsSpan = .day) {
        let energy = EnergyTimeline(history: history)
        _energy = State(initialValue: energy)
        _model = State(initialValue: TimelineModel(energy, span: span))
    }

    var body: some View {
        let history = energy.history
        let statistics = history.statistics(for: model.period)
        VStack(alignment: .leading, spacing: 16) {
            TimelineHeader(title: "Statistics", model: model)
            TimelineNavigation(model: model).card().pinnedToTop()
            UsageCard(energy: energy, model: model, statistics: statistics)
            if let costs = history.costs {
                CostCard(costs: costs, model: model)
                RodCard(costs: costs, flows: history.flows, model: model)
                CarCard(costs: costs, flows: history.flows, model: model)
                BatteryCard(costs: costs, capacity: history.capacity, model: model)
            }
            // A shorter page would jump, so a single day shows the whole history's highlights instead of none.
            let longer = statistics.completeDays > 1 ? statistics : history.wholeStatistics
            if longer.completeDays > 1 {
                HighlightsView(statistics: longer, isWhole: statistics.completeDays <= 1) { model.show(.day, around: $0) }.card()
                // The older years only have totals.
                let isWhole = longer.typicalDays == 0 || statistics.completeDays <= 1
                TypicalDayView(statistics: isWhole ? history.wholeStatistics : longer, isWhole: isWhole).card()
            }
            loadingNote
        }
        .pinsInside()
        .onAppear { model.refresh() }
        .background { TimelineRefresher(model: model, revision: { history.revision }) }
        .onChange(of: energy.subject) { model.refresh() }
        .onChange(of: scenePhase) { if scenePhase == .active { model.wake() } }
        .task(id: scenePhase) { if scenePhase == .active { await history.followToday() } }
    }

    @ViewBuilder
    private var loadingNote: some View {
        let history = energy.history
        if history.isLoading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading older days, so far back to \(history.available.lowerBound.text(.dateTime.day().month().year()))")
            }
            .font(.footnote).foregroundStyle(.secondary)
        } else if let error = history.error {
            Label("Couldn't load older days. \(error)", systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// What a chart and the numbers above it are about.
enum UsageSubject: CaseIterable {
    case house, solar

    var title: String { self == .house ? "House consumption" : "Solar production" }

    var parts: [UsagePart] {
        switch self {
        case .house: [
            UsagePart(name: "From solar", color: .direct, car: \.carFromSolar) { $0.houseFromSolar },
            UsagePart(name: "Heating rod", color: .rod, isApart: true) { $0.rod },
            UsagePart(name: "From battery", color: .discharging, car: \.carFromBattery) { $0.houseFromBattery },
            UsagePart(name: "From grid", color: .grid, car: \.carFromGrid) { $0.houseFromGrid },
        ]
        case .solar: [
            UsagePart(name: "Direct use", color: .direct, car: \.carFromSolar) { $0.houseFromSolar },
            UsagePart(name: "Heating rod", color: .rod) { $0.rodFromSolar },
            // Includes what is lost on the way.
            UsagePart(name: "To battery", color: .charging) { $0.solarToBattery },
            UsagePart(name: "Fed in", color: .fedIn) { $0.fedIn },
        ]
        }
    }

    /// What the headline says.
    func total(_ amounts: EnergyAmounts) -> Double { sum(parts.filter { !$0.isApart }, amounts) }
    /// As high as the bars are.
    func stacked(_ amounts: EnergyAmounts) -> Double { sum(parts, amounts) }

    private func sum(_ parts: [UsagePart], _ amounts: EnergyAmounts) -> Double { parts.reduce(0) { $0 + $1.value(amounts) } }
}

struct UsagePart: Identifiable {
    let name: String
    let color: Color
    /// It isn't a part of the total.
    var isApart = false
    /// How much of it probably went into the car.
    var car: (FlowSum) -> Double = { _ in 0 }
    let value: (EnergyAmounts) -> Double
    var id: String { name }
}

/// The total, its split, a chart and the key figures of one period.
private struct UsageCard: View {
    let energy: EnergyTimeline
    let model: TimelineModel
    /// Of the days where the timeline came to rest.
    let statistics: Statistics

    var body: some View {
        // Not the frame's own viewport: the text would then be laid out up to 120 times a second.
        let visible = energy.history.flows.sum(from: model.shown.start, to: model.shown.end)
        let amounts = visible.hours > 0 || visible.stacked > 0 ? visible.amounts : nil
        let total = amounts.map(energy.subject.total)
        VStack(spacing: 14) {
            Picker("Show", selection: Bindable(energy).subject) {
                Text("House").tag(UsageSubject.house)
                Text("Solar").tag(UsageSubject.solar)
            }
            .pickerStyle(.segmented)
            HStack(alignment: .firstTextBaseline) {
                Text(energy.subject.title).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(Format.energy(total)).font(.title3.bold()).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
            HStack(spacing: 0) {
                ForEach(Array(energy.subject.parts.enumerated()), id: \.element.id) { index, part in
                    if index > 0 { Divider() }
                    split(part, amounts, total)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            EnergyChart(energy: energy, model: model)
            // Daily totals say nothing about the car.
            figures(amounts, car: visible.hours > 0 && !energy.history.flows.hasOnlyTotals(at: model.shown.start) ? visible.car : nil)
            ComparisonView(span: statistics.period.span, comparison: statistics.comparison)
        }
        .card()
    }

    private func split(_ part: UsagePart, _ amounts: EnergyAmounts?, _ total: Double?) -> some View {
        VStack(spacing: 5) {
            Text(part.name).font(.subheadline).foregroundStyle(.secondary)
            Text(Format.energy(amounts.map(part.value))).font(.headline)
            Text(part.isApart ? "apart" : Format.percent(share(amounts.map(part.value), of: total))).font(.subheadline)
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func share(_ value: Double?, of total: Double?) -> Double? {
        guard let value, let total, total > 0 else { return nil }
        return value / total * 100
    }

    private func figures(_ amounts: EnergyAmounts?, car: Double?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            figure("Self-sufficient", "house", Format.percent(amounts?.selfSufficiency))
            figure("Solar kept", "sun.max", Format.percent(amounts?.ownUse))
            figure("Bought", "powerplug", Format.energy(amounts?.bought))
            figure("Car (est.)", "car", Format.energy(car))
        }
    }

    private func figure(_ name: String, _ icon: String, _ value: String) -> some View {
        VStack(spacing: 8) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Image(systemName: icon).font(.title2).foregroundStyle(Color.discharging).frame(height: 28)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Always as high, whether there is something to compare with or not, so that the page doesn't jump.
private struct ComparisonView: View {
    let span: StatisticsSpan?
    let comparison: Statistics.Comparison?

    var body: some View {
        VStack(spacing: 6) {
            Divider()
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            HStack(spacing: 14) {
                change("Solar", comparison?.solar)
                change("House", comparison?.house)
                change("Bought", comparison?.bought)
            }
            .frame(minHeight: 22)
        }
    }

    private var title: String {
        guard let comparison else { return span == .week ? "No week before to compare with" : "No values from a year earlier to compare with" }
        let days = comparison.days == 1 ? "1 day" : "\(comparison.days) days"
        return span == .week ? "Compared with the week before (\(days))" : "Compared with a year earlier (\(days))"
    }

    @ViewBuilder
    private func change(_ name: String, _ percent: Double?) -> some View {
        if let percent {
            HStack(spacing: 3) {
                Text(name).foregroundStyle(.secondary)
                Text("\(percent >= 0 ? "+" : "−")\(Int(abs(percent).rounded())) %").fontWeight(.semibold)
            }
            .font(.subheadline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

private struct LegendItem: Identifiable {
    let name: String
    let color: Color
    var isHatched = false
    /// The value at the selected place in the chart.
    var value: String?
    var id: String { name }
}

private struct Hatching: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for x in stride(from: rect.minX - rect.height, to: rect.maxX, by: 4) {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
        }
        return path
    }
}

private struct ChartLegend: View {
    let items: [LegendItem]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(items) { item in
                HStack(spacing: 6) {
                    Circle().fill(item.color).frame(width: 10, height: 10)
                        .overlay { if item.isHatched { Hatching().stroke(.white, lineWidth: 1.5).clipShape(.circle) } }
                    Text(item.name).foregroundStyle(.secondary)
                    if let value = item.value { Text(value).fontWeight(.semibold).monospacedDigit() }
                }
                .font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Hours from 0 to 24, each centered under its tick.
@AxisContentBuilder
private func hourMarks(every hours: Int) -> some AxisContent {
    AxisMarks(values: Array(stride(from: 0, through: 24, by: hours))) { value in
        // The default length runs through a centered label.
        AxisTick(length: 4)
        // Otherwise the 24 at the edge is dropped.
        AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
            if let hour = value.as(Int.self) { Text("\(hour)") }
        }
    }
}

/// The timeline with its legend and the values at the selected place.
private struct EnergyChart: View {
    let energy: EnergyTimeline
    let model: TimelineModel

    private struct Selected {
        var title: String
        var point: PowerPoint?
        var bar: FlowBar?
    }

    var body: some View {
        let detail = Detail(span: model.shown.span)
        let selected = selected(detail)
        VStack(spacing: 12) {
            HStack {
                Text(selected?.title ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let bar = selected?.bar, detail != .days || !energy.history.flows.hasOnlyTotals(at: bar.start) {
                    Button("Open") { model.show(detail.next, around: LocalDay(seconds: (bar.start + bar.end) / 2)) }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            .frame(height: 30)
            // As high as the longest legend, because the page would jump while zooming otherwise.
            ZStack(alignment: .top) {
                ChartLegend(items: powerItems(nil)).hidden()
                ChartLegend(items: detail.isPower ? powerItems(selected) : barItems(selected))
            }
            TimelineChart(model: model, right: 24) { viewport, range in
                EnergyDrawing(
                    detail: Detail(span: viewport.span), viewport: viewport, step: ChartScale.fitting(range.upperBound * 0.999).step,
                    flows: energy.history.flows, fine: energy.history.fine, subject: energy.subject,
                    selection: model.selection
                )
            }
                .accessibilityElement()
                .accessibilityLabel("Energy timeline, \(model.shown.title)")
                .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
        }
        .sensoryFeedback(.selection, trigger: model.selection)
    }

    private func selected(_ detail: Detail) -> Selected? {
        guard let time = model.selection, time >= model.shown.start, time <= model.shown.end else { return nil }
        guard detail.isPower else {
            return energy.bar(at: time, in: model.shown).map { Selected(title: detail.title($0.day), bar: $0) }
        }
        guard let point = energy.point(at: time, detail) else { return nil }
        return Selected(title: Date(timeIntervalSince1970: point.time).text(.dateTime.weekday().day().month().hour().minute()), point: point)
    }

    private func powerItems(_ selected: Selected?) -> [LegendItem] {
        let watts = selected?.point?.watts
        var items = PowerFlow.all.enumerated().map { index, flow in
            LegendItem(name: flow.name, color: flow.color, value: watts.map { Format.power(index == 1 ? selected?.point?.rodW : Double($0[index])) })
        }
        // With the rod, as high as the black line. Elsewhere "house" is without it.
        items.append(LegendItem(name: "Total use", color: .primary, value: watts.map { Format.power(Double($0[0] + $0[1] + $0[2] + $0[3])) }))
        items.append(carItem(selected?.point.map { Format.power($0.carW) }))
        items.append(LegendItem(name: "Battery level", color: .level, value: selected?.point.map { Format.percent($0.batteryPercent) }))
        return items
    }

    private func carItem(_ value: String?) -> LegendItem {
        LegendItem(name: "Car (est.)", color: .secondary, isHatched: true, value: value)
    }

    private func barItems(_ selected: Selected?) -> [LegendItem] {
        let parts = energy.subject.parts
        return parts.map { part in
            LegendItem(name: part.name, color: part.color, value: selected?.bar.map { Format.energy(part.value($0.sum.amounts)) })
        } + [carItem(selected?.bar.map { bar in
            // Daily totals say nothing about the car.
            energy.history.flows.hasOnlyTotals(at: bar.start) ? "–" : Format.energy(parts.reduce(0) { $0 + $1.car(bar.sum) })
        })]
    }
}

private struct HighlightsView: View {
    let statistics: Statistics
    let isWhole: Bool
    let open: (LocalDay) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Highlights").font(.headline)
            Text(isWhole ? "Whole history" : "Of the \(statistics.completeDays) visible days").font(.caption).foregroundStyle(.secondary)
            record("Most solar", statistics.bestSolar)
            record("Highest use", statistics.highestUse)
            record("Lowest use", statistics.lowestUse)
            row("Days at least 95 % self-sufficient", "\(statistics.independentDays) of \(statistics.completeDays)")
            row("Longest run of such days", "\(statistics.longestIndependentRun)")
            if let average = statistics.averagePerDay {
                row("Average use per day", Format.energy(average.house))
                row("Average solar per day", Format.energy(average.solar))
            }
        }
    }

    @ViewBuilder
    private func record(_ name: String, _ record: Statistics.Record?) -> some View {
        if let record {
            Button { open(record.day) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name)
                        Text(record.day.text(.dateTime.weekday().day().month().year())).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(Format.energy(record.wattHours)).fontWeight(.semibold).monospacedDigit()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .font(.subheadline).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

private struct TypicalDayView: View {
    let statistics: Statistics
    let isWhole: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Typical day").font(.headline)
            Text("Average power per hour, \(statistics.typicalDays) \(isWhole ? "days of all history" : "visible days")").font(.caption).foregroundStyle(.secondary)
            Chart {
                line("House", statistics.typicalHouse)
                line("Solar", statistics.typicalSolar)
            }
            .chartForegroundStyleScale(["House": Color.primary, "Solar": Color.fedIn])
            .chartXScale(domain: 0...24)
            .chartXAxis { hourMarks(every: 6) }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .chartYAxisLabel("kW")
            .frame(height: 160)
            .widerInCard()
        }
    }

    private func line(_ name: String, _ hours: [Double]) -> some ChartContent {
        ForEach(Array(hours.enumerated()), id: \.offset) { hour, watts in
            LineMark(x: .value("Hour", Double(hour) + 0.5), y: .value("kW", watts / 1000))
                .foregroundStyle(by: .value("Series", name))
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2))
        }
    }
}

extension Detail {
    /// Names the bar that begins on a day.
    func title(_ day: LocalDay) -> String {
        switch self {
        case .months: day.text(.dateTime.month(.wide).year())
        case .weeks: "Week from \(day.text(.dateTime.day().month().year()))"
        default: day.text(.dateTime.weekday().day().month().year())
        }
    }
}

private extension Detail {
    /// What a tapped bar opens as.
    var next: StatisticsSpan { self == .days ? .day : self == .weeks ? .week : .month }
}
