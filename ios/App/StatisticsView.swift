import Charts
import FeynmanCore
import SwiftUI

struct StatisticsView: View {
    let history: HistoryModel
    @State var span = StatisticsSpan.day
    @State private var day = LocalDay(.now)
    @State private var picksDate = false
    @State private var daySubject = UsageSubject.house
    @State private var periodSubject = UsageSubject.solar

    var body: some View {
        let period = StatisticsPeriod(span, around: day, available: history.available)
        let statistics = history.statistics(for: period)
        VStack(alignment: .leading, spacing: 16) {
            Text("Statistics").font(.title2.bold())
            VStack(spacing: 10) {
                Picker("Period", selection: $span) {
                    ForEach(StatisticsSpan.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                navigation(period)
            }
            .card()

            if span == .day {
                dayCard(statistics)
            } else {
                periodCard(statistics)
                if statistics.completeDays > 1 {
                    HighlightsView(statistics: statistics) { day in
                        span = .day
                        self.day = day
                    }
                    .card()
                    TypicalDayView(statistics: statistics).card()
                }
            }
            loadingNote
        }
        .task(id: span == .day ? period.days.lowerBound : nil) {
            if span == .day { await history.follow(period.days.lowerBound) }
        }
    }

    /// Keeps its height while a day loads. A shorter page would make the scroll view jump up.
    private func dayCard(_ statistics: Statistics) -> some View {
        let day = statistics.period.days.lowerBound
        let rows = history.rows.flatMap { $0.day == day ? $0.rows : nil }
        return UsageCard(statistics: statistics, subject: $daySubject, isMissing: rows?.isEmpty != false) {
            DayChart(points: DayCurve.points(rows ?? [])).id(day)
                .overlay {
                    if rows == nil {
                        ProgressView("Reading the inverter's log…")
                    } else if rows?.isEmpty == true {
                        Text("The inverter has no log for this day").foregroundStyle(.secondary)
                    }
                }
        }
    }

    private func periodCard(_ statistics: Statistics) -> some View {
        UsageCard(statistics: statistics, subject: $periodSubject, isMissing: statistics.bars.isEmpty) {
            PeriodChart(slots: slots(statistics), subject: periodSubject) { span, day in
                self.span = span
                self.day = day
            }
            .id(statistics.period.days)
            .overlay {
                if statistics.bars.isEmpty { Text("No values for this period yet").foregroundStyle(.secondary) }
            }
        }
    }

    private func navigation(_ period: StatisticsPeriod) -> some View {
        HStack {
            step(-1, "Earlier", "chevron.left", period)
            Spacer()
            Button { picksDate = true } label: { Text(period.title).font(.headline) }
                .buttonStyle(.plain).disabled(span == .all)
                .popover(isPresented: $picksDate) { datePicker }
            Spacer()
            step(1, "Later", "chevron.right", period)
        }
    }

    private func step(_ steps: Int, _ name: String, _ icon: String, _ period: StatisticsPeriod) -> some View {
        let target = period.shifted(by: steps, available: history.available)
        return Button {
            if let target { day = target.days.lowerBound }
        } label: {
            Image(systemName: icon).font(.headline).frame(width: 44, height: 36)
        }
        .disabled(target == nil)
        .accessibilityLabel(name)
    }

    private var datePicker: some View {
        let available = history.available
        return DatePicker(
            "Day",
            selection: Binding(get: { day.date }, set: { day = LocalDay($0); picksDate = false }),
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

    /// Days without values keep their place, so that a gap looks like one.
    private func slots(_ statistics: Statistics) -> [ChartSlot] {
        let known = Dictionary(statistics.bars.map { ($0.start, $0.amounts) }) { $1 }
        let period = statistics.period
        let byMonth = period.span == .year || period.span == .all
        var starts: [LocalDay] = []
        var next = byMonth ? LocalDay(year: period.days.lowerBound.year, month: period.days.lowerBound.month, day: 1) : period.days.lowerBound
        while next <= period.days.upperBound {
            starts.append(next)
            next = byMonth ? next.adding(1, .month) : next.adding(1)
        }
        return starts.map { start in
            let label: String? = switch period.span {
            case .day: nil
            case .week: start.text(.dateTime.weekday(.abbreviated))
            case .month: start.day == 1 || start.day % 5 == 0 ? "\(start.day)" : nil
            case .year: start.text(.dateTime.month(.narrow))
            case .all: start.month % 3 == 1 ? "\(start.text(.dateTime.month(.abbreviated))) ’\(start.year % 100)" : nil
            }
            return ChartSlot(
                id: start.description, label: label,
                title: start.text(byMonth ? .dateTime.month(.wide).year() : .dateTime.weekday().day().month()),
                amounts: known[start] ?? EnergyAmounts(),
                target: known[start] == nil ? nil : (byMonth ? .month : .day, start)
            )
        }
    }
}

struct ChartSlot: Identifiable {
    let id: String
    /// Only some slots are labelled, so that the labels don't collide.
    let label: String?
    let title: String
    let amounts: EnergyAmounts
    let target: (StatisticsSpan, LocalDay)?
}

/// What a chart and the numbers above it are about.
private enum UsageSubject: CaseIterable {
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
}

private struct UsagePart: Identifiable {
    let name: String
    let color: Color
    let value: (EnergyAmounts) -> Double
    var id: String { name }
}

/// The total, its split, a chart and the key figures of one period.
private struct UsageCard<ChartContent: View>: View {
    let statistics: Statistics
    @Binding var subject: UsageSubject
    var isMissing = false
    @ViewBuilder let chart: ChartContent

    var body: some View {
        let amounts = statistics.amounts
        let total = isKnown ? subject.parts.map { $0.value(amounts) }.reduce(0, +) : nil
        VStack(spacing: 20) {
            Picker("Show", selection: $subject) {
                Text("House").tag(UsageSubject.house)
                Text("Solar").tag(UsageSubject.solar)
            }
            .pickerStyle(.segmented)
            VStack(spacing: 6) {
                Text(subject.title).font(.headline)
                Text(Format.energy(total)).font(.title.bold()).monospacedDigit()
            }
            HStack(spacing: 0) {
                ForEach(Array(subject.parts.enumerated()), id: \.element.id) { index, part in
                    if index > 0 { Divider() }
                    split(part, amounts, total)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            chart
            figures
            if let comparison = statistics.comparison { ComparisonView(span: statistics.period.span, comparison: comparison) }
        }
        .card()
    }

    /// Totals of finished days are known before their chart is loaded.
    private var isKnown: Bool { !isMissing || statistics.amounts != EnergyAmounts() }

    private func split(_ part: UsagePart, _ amounts: EnergyAmounts, _ total: Double?) -> some View {
        VStack(spacing: 5) {
            Text(part.name).font(.subheadline).foregroundStyle(.secondary)
            Text(Format.energy(total == nil ? nil : part.value(amounts))).font(.headline)
            Text(Format.percent(total.flatMap { $0 > 0 ? part.value(amounts) / $0 * 100 : nil })).font(.subheadline)
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var figures: some View {
        HStack(alignment: .top, spacing: 8) {
            figure("Self-sufficient", "house", Format.percent(statistics.amounts.selfSufficiency))
            figure("Solar kept", "sun.max", Format.percent(statistics.amounts.ownUse))
            figure("Bought", "powerplug", Format.energy(isKnown ? statistics.amounts.bought : nil))
            figure("Car (est.)", "car", Format.energy(isKnown ? statistics.car : nil))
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

private struct ComparisonView: View {
    let span: StatisticsSpan
    let comparison: Statistics.Comparison

    var body: some View {
        VStack(spacing: 6) {
            Divider()
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                change("Solar", comparison.solar)
                change("House", comparison.house)
                change("Bought", comparison.bought)
            }
        }
    }

    private var title: String {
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

/// The day as filled areas. The lower three add up to the house line; charging and feed-in lie on top of it.
private struct DayChart: View {
    let points: [DayPoint]
    @AppStorage("showsBatteryLevel") private var showsBattery = true
    @State private var selectedHour: Double?

    private struct Flow {
        let name: String
        let color: Color
        let watts: (DayPoint) -> Double
    }

    private static let flows = [
        Flow(name: "Direct use", color: .direct) { $0.directW },
        Flow(name: "Battery discharging", color: .discharging) { $0.dischargingW },
        Flow(name: "From the grid", color: .grid) { $0.gridW },
        Flow(name: "Battery charging", color: .charging) { $0.chargingW },
        Flow(name: "Fed into the grid", color: .fedIn) { $0.fedInW },
    ]

    var body: some View {
        let scale = DayCurve.scale(for: (points.map(\.stackedW).max() ?? 4000) / 1000)
        let selected = selectedHour.flatMap { hour in points.min { abs($0.hour - hour) < abs($1.hour - hour) } }
        VStack(spacing: 12) {
            Toggle("Show battery level", isOn: $showsBattery).font(.subheadline)
            Text(selected.map { "At \(clock($0.hour))" } ?? "Tap the chart for values").font(.caption).foregroundStyle(.secondary)
            ChartLegend(items: legend(selected))
            chart(top: scale.top, step: scale.step, selected: selected)
        }
    }

    private func legend(_ selected: DayPoint?) -> [LegendItem] {
        var items = Self.flows.map { flow in LegendItem(name: flow.name, color: flow.color, value: selected.map { Format.power(flow.watts($0)) }) }
        items.append(LegendItem(name: "House", color: .primary, value: selected.map { Format.power($0.houseW) }))
        if showsBattery { items.append(LegendItem(name: "Battery level", color: .level, value: selected.map { Format.percent($0.batteryPercent) })) }
        return items
    }

    private func clock(_ hour: Double) -> String {
        let minutes = Int((hour * 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    private func chart(top: Double, step: Double, selected: DayPoint?) -> some View {
        Chart {
            ForEach(Self.flows, id: \.name) { flow in
                ForEach(points) { point in
                    AreaMark(x: .value("Hour", point.hour), y: .value("kW", flow.watts(point) / 1000), stacking: .standard)
                        .foregroundStyle(by: .value("Flow", flow.name))
                }
            }
            ForEach(points) { point in
                LineMark(x: .value("Hour", point.hour), y: .value("kW", point.houseW / 1000), series: .value("Line", "House"))
                    .foregroundStyle(Color.primary).lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            if showsBattery {
                ForEach(points.filter { $0.batteryPercent != nil }) { point in
                    // Drawn on the kW axis, with 100 % at its top; the right axis has the matching labels.
                    LineMark(
                        x: .value("Hour", point.hour), y: .value("Level", (point.batteryPercent ?? 0) / 100 * top),
                        series: .value("Line", "Battery level")
                    )
                    .foregroundStyle(Color.level).lineStyle(StrokeStyle(lineWidth: 1.5))
                }
            }
            if let selected {
                RuleMark(x: .value("Hour", selected.hour)).foregroundStyle(Color.primary.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartForegroundStyleScale(domain: Self.flows.map(\.name), range: Self.flows.map(\.color))
        .chartLegend(.hidden)
        .chartXScale(domain: 0...24)
        .chartYScale(domain: 0...top)
        .chartXAxis { hourMarks(every: 3) }
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(stride(from: 0, through: top, by: step))) {
                AxisGridLine()
                // By default 2.5 is rounded to 2.
                AxisValueLabel(format: FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2)))
            }
            if showsBattery {
                AxisMarks(position: .trailing, values: [0, 0.25, 0.5, 0.75, 1].map { $0 * top }) { value in
                    AxisValueLabel { Text("\(value.index * 25) %") }
                }
            }
        }
        .chartYAxisLabel("kW", position: .topLeading)
        .chartXSelection(value: $selectedHour)
        // The chart's own gesture forgets the place as soon as the finger lifts.
        .chartGesture { chart in
            SpatialTapGesture().onEnded { chart.selectXValue(at: $0.location.x) }
        }
        .frame(height: 220)
        .sensoryFeedback(.selection, trigger: selected?.hour)
    }
}

/// One stacked bar for each day or month.
private struct PeriodChart: View {
    let slots: [ChartSlot]
    let subject: UsageSubject
    let open: (StatisticsSpan, LocalDay) -> Void
    @State private var selectedId: String?

    var body: some View {
        let selected = slots.first { $0.id == selectedId }
        VStack(spacing: 12) {
            HStack {
                Text(selected?.title ?? "Tap a bar for values").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let target = selected?.target {
                    Button("Open") { open(target.0, target.1) }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            .frame(minHeight: 30)
            ChartLegend(items: subject.parts.map { part in
                LegendItem(name: part.name, color: part.color, value: selected.map { Format.energy(part.value($0.amounts)) })
            })
            chart
        }
    }

    private var chart: some View {
        Chart {
            ForEach(slots) { slot in
                ForEach(subject.parts) { part in
                    BarMark(x: .value("Time", slot.id), y: .value("kWh", part.value(slot.amounts) / 1000), width: .ratio(0.6))
                        .foregroundStyle(part.color)
                        .opacity(selectedId == nil || selectedId == slot.id ? 1 : 0.35)
                }
            }
        }
        .chartXScale(domain: slots.map(\.id))
        .chartXSelection(value: Binding(get: { selectedId }, set: { selectedId = $0 == selectedId ? nil : $0 }))
        // The chart's own gesture forgets the bar as soon as the finger lifts, before "Open" can be pressed.
        .chartGesture { chart in
            SpatialTapGesture().onEnded { chart.selectXValue(at: $0.location.x) }
        }
        .chartXAxis {
            AxisMarks(values: slots.filter { $0.label != nil }.map(\.id)) { value in
                AxisValueLabel {
                    if let id = value.as(String.self), let label = slots.first(where: { $0.id == id })?.label {
                        Text(label).fixedSize()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) {
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .chartYAxisLabel("kWh", position: .topLeading)
        .frame(height: 220)
        .sensoryFeedback(.selection, trigger: selectedId)
    }
}

private struct HighlightsView: View {
    let statistics: Statistics
    let open: (LocalDay) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Highlights").font(.headline)
            record("Most solar", statistics.bestSolar)
            record("Highest use", statistics.highestUse)
            record("Lowest use", statistics.lowestUse)
            row("Days at least 95 % self-sufficient", "\(statistics.independentDays) of \(statistics.completeDays)")
            if statistics.longestIndependentRun > 1 { row("Longest run of such days", "\(statistics.longestIndependentRun) days") }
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
    func text(_ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = Self.calendar.timeZone
        return date.formatted(style)
    }
}

/// The colors of the inverter maker's app, shifted until neighbors also differ for colorblind people, in both modes.
private extension Color {
    static let direct = adaptive(light: 0x86AB24, dark: 0x8AAD2F)
    static let discharging = adaptive(light: 0x1F5C9E, dark: 0x2F74BD)
    static let grid = adaptive(light: 0x868C8F, dark: 0xB4BABD)
    static let charging = adaptive(light: 0x5BBCF2, dark: 0x3F9FD6)
    static let fedIn = adaptive(light: 0xEBA523, dark: 0xD9982A)
    static let level = adaptive(light: 0xD6246B, dark: 0xEF5A94)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: 1
            )
        })
    }
}
