import Charts
import FeynmanCore
import SwiftUI

struct StatisticsView: View {
    @State private var model: TimelineModel
    @State private var picksDate = false
    @Environment(\.scenePhase) private var scenePhase

    init(history: HistoryModel, span: StatisticsSpan = .day) {
        _model = State(initialValue: TimelineModel(history: history, span: span))
    }

    var body: some View {
        let history = model.history
        let statistics = history.statistics(for: model.period)
        VStack(alignment: .leading, spacing: 16) {
            Text("Statistics").font(.title2.bold())
            VStack(spacing: 10) {
                Picker("Period", selection: Binding { model.span } set: { if let span = $0 { model.show(span) } }) {
                    ForEach(StatisticsSpan.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                navigation
            }
            .card()
            UsageCard(model: model, statistics: statistics)
            // A shorter page would jump, so a single day shows the whole history's highlights instead of none.
            let longer = statistics.completeDays > 1 ? statistics : history.wholeStatistics
            if longer.completeDays > 1 {
                HighlightsView(statistics: longer, isWhole: statistics.completeDays <= 1) { model.show($0) }.card()
                TypicalDayView(statistics: longer).card()
            }
            loadingNote
        }
        .onAppear { model.refresh() }
        .onChange(of: history.revision) { model.refresh() }
        .onChange(of: scenePhase) { if scenePhase == .active { model.wake() } }
        .task(id: scenePhase) { if scenePhase == .active { await history.followToday() } }
    }

    private var navigation: some View {
        HStack {
            step(-1, "Earlier", "chevron.left")
            Spacer()
            Button { picksDate = true } label: {
                Text(title).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $picksDate) { datePicker }
            Spacer()
            step(1, "Later", "chevron.right")
        }
    }

    private var title: String {
        if let span = model.span {
            let middle = LocalDay(Date(timeIntervalSince1970: model.shown.middle))
            let period = StatisticsPeriod(span, around: middle, available: model.history.available)
            if Viewport(period.days) == model.shown { return period.title }
        }
        return model.shown.title
    }

    private func step(_ direction: Int, _ name: String, _ icon: String) -> some View {
        Button { model.step(direction) } label: {
            Image(systemName: icon).font(.headline).frame(width: 44, height: 36)
        }
        .disabled(!model.canStep(direction))
        .accessibilityLabel(name)
    }

    private var datePicker: some View {
        let available = model.history.available
        let middle = LocalDay(Date(timeIntervalSince1970: model.settled.middle))
        return DatePicker(
            "Day",
            selection: Binding {
                min(max(middle, available.lowerBound), available.upperBound).date
            } set: {
                model.show(LocalDay($0))
                picksDate = false
            },
            in: available.lowerBound.date...available.upperBound.date.addingTimeInterval(12 * 3600 - 1),
            displayedComponents: .date
        )
        .datePickerStyle(.graphical).labelsHidden()
        .environment(\.timeZone, LocalDay.calendar.timeZone)
        .environment(\.calendar, LocalDay.calendar)
        .padding().frame(width: 330)
        .presentationCompactAdaptation(.popover)
    }

    @ViewBuilder
    private var loadingNote: some View {
        let history = model.history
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
            UsagePart(name: "From solar", color: .direct) { $0.houseFromSolar },
            UsagePart(name: "From battery", color: .discharging) { $0.houseFromBattery },
            UsagePart(name: "From grid", color: .grid) { $0.houseFromGrid },
        ]
        case .solar: [
            UsagePart(name: "Direct use", color: .direct) { $0.houseFromSolar },
            // Includes what is lost on the way.
            UsagePart(name: "To battery", color: .charging) { $0.solarToBattery },
            UsagePart(name: "Fed in", color: .fedIn) { $0.fedIn },
        ]
        }
    }

    func total(_ amounts: EnergyAmounts) -> Double { parts.reduce(0) { $0 + $1.value(amounts) } }
}

struct UsagePart: Identifiable {
    let name: String
    let color: Color
    let value: (EnergyAmounts) -> Double
    var id: String { name }
}

/// The total, its split, a chart and the key figures of one period.
private struct UsageCard: View {
    let model: TimelineModel
    /// Of the days where the timeline came to rest.
    let statistics: Statistics

    var body: some View {
        // Not the frame's own viewport: the text would then be laid out up to 120 times a second.
        let visible = model.history.flows.hours.sum(from: model.shown.start, to: model.shown.end)
        let amounts = visible.hours > 0 ? visible.amounts : nil
        let total = amounts.map(model.subject.total)
        VStack(spacing: 20) {
            Picker("Show", selection: Bindable(model).subject) {
                Text("House").tag(UsageSubject.house)
                Text("Solar").tag(UsageSubject.solar)
            }
            .pickerStyle(.segmented)
            VStack(spacing: 6) {
                Text(model.subject.title).font(.headline)
                Text(Format.energy(total)).font(.title.bold()).monospacedDigit()
            }
            HStack(spacing: 0) {
                ForEach(Array(model.subject.parts.enumerated()), id: \.element.id) { index, part in
                    if index > 0 { Divider() }
                    split(part, amounts, total)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            TimelineSection(model: model)
            figures(amounts)
            ComparisonView(span: statistics.period.span, comparison: statistics.comparison)
        }
        .card()
    }

    private func split(_ part: UsagePart, _ amounts: EnergyAmounts?, _ total: Double?) -> some View {
        VStack(spacing: 5) {
            Text(part.name).font(.subheadline).foregroundStyle(.secondary)
            Text(Format.energy(amounts.map(part.value))).font(.headline)
            Text(Format.percent(share(amounts.map(part.value), of: total))).font(.subheadline)
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func share(_ value: Double?, of total: Double?) -> Double? {
        guard let value, let total, total > 0 else { return nil }
        return value / total * 100
    }

    private func figures(_ amounts: EnergyAmounts?) -> some View {
        // The estimate for the car only exists for whole nights.
        let car = model.settled.span > 0.9 * 86400 && amounts != nil ? statistics.car : nil
        return HStack(alignment: .top, spacing: 8) {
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
    /// The value at the selected place in the chart.
    var value: String?
    var id: String { name }
}

private struct ChartLegend: View {
    let items: [LegendItem]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(items) { item in
                HStack(spacing: 6) {
                    Circle().fill(item.color).frame(width: 10, height: 10)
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
private struct TimelineSection: View {
    let model: TimelineModel
    @AppStorage("showsBatteryLevel") private var showsBattery = true

    private struct Selected {
        var title: String
        var point: PowerPoint?
        var bar: FlowBar?
    }

    var body: some View {
        let detail = Detail(span: model.shown.span)
        let selected = selected(detail)
        VStack(spacing: 12) {
            Toggle("Show battery level", isOn: $showsBattery).font(.subheadline).disabled(!detail.isPower)
            HStack {
                Text(selected?.title ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let bar = selected?.bar {
                    Button("Open") { model.open(bar) }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            .frame(height: 30)
            // As high as the longest legend, because the page would jump while zooming otherwise.
            ZStack(alignment: .top) {
                ChartLegend(items: powerItems(nil)).hidden()
                ChartLegend(items: detail.isPower ? powerItems(selected) : barItems(selected))
            }
            TimelineChart(model: model, showsBattery: showsBattery)
                .accessibilityElement()
                .accessibilityLabel("Energy timeline, \(model.shown.title)")
                .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
        }
        .sensoryFeedback(.selection, trigger: model.selection)
    }

    private func selected(_ detail: Detail) -> Selected? {
        guard let time = model.selection, time >= model.shown.start, time <= model.shown.end else { return nil }
        let flows = model.history.flows
        guard detail.isPower else {
            return flows.bars(detail, in: model.shown).first { ($0.start..<$0.end).contains(time) }
                .map { Selected(title: $0.title(detail), bar: $0) }
        }
        let moment = Viewport(start: time, end: time + Viewport.shortest)
        guard let point = flows.power(detail, in: moment, fine: model.history.fine).min(by: { abs($0.time - time) < abs($1.time - time) })
        else { return nil }
        return Selected(title: Date(timeIntervalSince1970: point.time).text(.dateTime.weekday().day().month().hour().minute()), point: point)
    }

    private func powerItems(_ selected: Selected?) -> [LegendItem] {
        let watts = selected?.point?.watts
        var items = PowerFlow.all.enumerated().map { index, flow in
            LegendItem(name: flow.name, color: flow.color, value: watts.map { Format.power(Double($0[index])) })
        }
        items.append(LegendItem(name: "House", color: .primary, value: watts.map { Format.power(Double($0[0] + $0[1] + $0[2])) }))
        if showsBattery {
            items.append(LegendItem(name: "Battery level", color: .level, value: selected?.point.map { Format.percent($0.batteryPercent) }))
        }
        return items
    }

    private func barItems(_ selected: Selected?) -> [LegendItem] {
        model.subject.parts.map { part in
            LegendItem(name: part.name, color: part.color, value: selected?.bar.map { Format.energy(part.value($0.sum.amounts)) })
        }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Typical day").font(.headline)
            Text("Average power at each hour, over \(statistics.completeDays) days").font(.caption).foregroundStyle(.secondary)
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

private extension StatisticsSpan {
    var name: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .all: "All"
        }
    }
}

private extension StatisticsPeriod {
    var title: String {
        let first = days.lowerBound, last = days.upperBound
        switch span {
        case .day:
            if first == LocalDay(.now) { return "Today" }
            if first == LocalDay(.now).adding(-1) { return "Yesterday" }
            return first.text(.dateTime.weekday().day().month().year())
        case .week: return "\(first.text(.dateTime.day().month())) – \(last.text(.dateTime.day().month().year()))"
        case .month: return first.text(.dateTime.month(.wide).year())
        case .year: return first.text(.dateTime.year())
        case .all: return "Since \(first.text(.dateTime.day().month().year()))"
        }
    }
}

private extension LocalDay {
    func text(_ style: Date.FormatStyle) -> String { date.text(style) }
}

private extension Date {
    func text(_ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = LocalDay.calendar.timeZone
        return formatted(style)
    }
}

private extension FlowBar {
    func title(_ detail: Detail) -> String {
        switch detail {
        case .months: day.text(.dateTime.month(.wide).year())
        case .weeks: "Week from \(day.text(.dateTime.day().month().year()))"
        default: day.text(.dateTime.weekday().day().month().year())
        }
    }
}

private extension Viewport {
    var title: String {
        let first = Date(timeIntervalSince1970: start), last = Date(timeIntervalSince1970: end)
        let time = Date.FormatStyle.dateTime.hour().minute()
        if span < 86400 * 1.5 {
            return "\(first.text(.dateTime.weekday().day().month())), \(first.text(time)) – \(last.text(time))"
        }
        // Ending at midnight, a stretch doesn't include the next day.
        return "\(first.text(.dateTime.day().month().year())) – \(last.addingTimeInterval(-60).text(.dateTime.day().month().year()))"
    }
}
