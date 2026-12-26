import Charts
import FeynmanCore
import SwiftUI

struct StatisticsView: View {
    let history: HistoryModel
    /// The inverter's own totals, which are newer than its log.
    let today: EnergyStats?
    @State var span = StatisticsSpan.day
    @State private var day = LocalDay(.now)
    @State private var picksDate = false

    var body: some View {
        let period = StatisticsPeriod(span, around: day, available: history.available)
        let statistics = history.statistics(for: period)
        VStack(alignment: .leading, spacing: 16) {
            Text("Statistics").font(.title2.bold())
            Picker("Period", selection: $span) {
                ForEach(StatisticsSpan.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            navigation(period)

            if statistics.bars.isEmpty && span != .day {
                message("No values for this period yet").card()
            } else {
                TotalsView(statistics: statistics, stats: isToday(period) ? today ?? statistics.amounts.stats : statistics.amounts.stats).card()
                if span == .day {
                    dayCards(period.days.lowerBound)
                } else {
                    EnergyChart(slots: slots(statistics)) { span, day in
                        self.span = span
                        self.day = day
                    }
                    .id(period.days)
                    .card()
                    if statistics.completeDays > 1 {
                        HighlightsView(statistics: statistics) { day in
                            span = .day
                            self.day = day
                        }
                        .card()
                        TypicalDayView(statistics: statistics).card()
                    }
                }
            }
            loadingNote
        }
        .task(id: span == .day ? period.days.lowerBound : nil) {
            if span == .day { await history.follow(period.days.lowerBound) }
        }
    }

    private func isToday(_ period: StatisticsPeriod) -> Bool {
        period.span == .day && period.days.lowerBound == LocalDay(.now)
    }

    @ViewBuilder
    private func dayCards(_ day: LocalDay) -> some View {
        if let loaded = history.rows, loaded.day == day {
            if loaded.rows.isEmpty {
                message("The inverter has no log for this day").card()
            } else {
                EnergyChart(slots: hourSlots(loaded.rows), open: nil).id(day).card()
                BatteryDayView(day: day, rows: loaded.rows).card()
            }
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Reading the inverter's log…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 80).card()
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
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

    private func hourSlots(_ rows: [LogRow]) -> [ChartSlot] {
        EnergyDay.hours(rows).enumerated().map { hour, amounts in
            ChartSlot(id: "\(hour)", label: hour % 6 == 0 ? "\(hour)" : nil, title: "\(hour)–\(hour + 1) h", amounts: amounts, target: nil)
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
            case .month: start.day % 7 == 1 ? "\(start.day)" : nil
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

/// Stacked bars: where the house got its energy, or where the solar energy went.
private struct EnergyChart: View {
    enum Subject: CaseIterable { case house, solar }

    let slots: [ChartSlot]
    let open: ((StatisticsSpan, LocalDay) -> Void)?
    @State private var subject = Subject.house
    @State private var selectedId: String?

    private struct Part: Identifiable {
        let name: String
        let color: Color
        let value: (EnergyAmounts) -> Double
        var id: String { name }
    }

    var body: some View {
        let selected = slots.first { $0.id == selectedId }
        let shown = selected?.amounts ?? slots.map(\.amounts).reduce(EnergyAmounts(), +)
        let total = parts.map { $0.value(shown) }.reduce(0, +)
        VStack(alignment: .leading, spacing: 12) {
            Picker("Show", selection: $subject) {
                Text("House").tag(Subject.house)
                Text("Solar").tag(Subject.solar)
            }
            .pickerStyle(.segmented)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selected?.title ?? (subject == .house ? "Used by the house" : "Produced by the panels"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(Format.energy(total)).font(.title2.bold()).monospacedDigit()
                }
                Spacer()
                if let open, let target = selected?.target {
                    Button("Open") { open(target.0, target.1) }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            chart
            ForEach(parts) { part in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(part.color).frame(width: 12, height: 12)
                    Text(part.name)
                    Spacer()
                    Text(Format.energy(part.value(shown))).fontWeight(.semibold)
                    Text(total > 0 ? Format.percent(part.value(shown) / total * 100) : "–")
                        .foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                }
                .font(.subheadline).monospacedDigit()
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var parts: [Part] {
        switch subject {
        case .house: [
            Part(name: "Direct from solar", color: .solar) { $0.houseFromSolar },
            Part(name: "From the battery", color: .battery) { $0.houseFromBattery },
            Part(name: "From the grid", color: .grid) { $0.houseFromGrid },
        ]
        case .solar: [
            Part(name: "Used directly", color: .solar) { $0.houseFromSolar },
            Part(name: "Into the battery, with losses", color: .battery) { $0.solarToBattery },
            Part(name: "Fed into the grid", color: .grid) { $0.fedIn },
        ]
        }
    }

    private var chart: some View {
        Chart {
            ForEach(slots) { slot in
                ForEach(parts) { part in
                    BarMark(x: .value("Time", slot.id), y: .value("kWh", part.value(slot.amounts) / 1000), width: .ratio(0.8))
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
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .chartYAxisLabel("kWh")
        .frame(height: 190)
        .sensoryFeedback(.selection, trigger: selectedId)
    }
}

private struct TotalsView: View {
    let statistics: Statistics
    let stats: EnergyStats

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), spacing: 14) {
                item("Solar", Format.energy(stats.solarWh))
                item("House", Format.energy(stats.houseWh))
                item("Bought", Format.energy(stats.boughtWh))
                item("Fed in", Format.energy(stats.fedInWh))
                item("Battery in", Format.energy(stats.batteryInWh))
                item("Battery out", Format.energy(stats.batteryOutWh))
                item("Self-sufficient", Format.percent(stats.selfSufficiencyPercent))
                item("Solar kept", Format.percent(ownUse))
                item("Car (est.)", Format.energy(statistics.car))
            }
            if let comparison = statistics.comparison {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(comparisonTitle(comparison)).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        change("Solar", comparison.solar)
                        change("House", comparison.house)
                        change("Bought", comparison.bought)
                    }
                }
            }
        }
    }

    private var ownUse: Double? {
        guard let solar = stats.solarWh, solar > 0, let fedIn = stats.fedInWh else { return nil }
        return min(100, max(0, (1 - fedIn / solar) * 100))
    }

    private func comparisonTitle(_ comparison: Statistics.Comparison) -> String {
        let days = comparison.days == 1 ? "1 day" : "\(comparison.days) days"
        return statistics.period.span == .week ? "Compared with the week before (\(days))" : "Compared with a year earlier (\(days))"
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

    private func item(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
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
            .chartForegroundStyleScale(["House": Color.primary, "Solar": Color.solar])
            .chartXScale(domain: 0...24)
            .chartXAxis { AxisMarks(values: [0, 6, 12, 18, 24]) }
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

private struct BatteryDayView: View {
    let day: LocalDay
    let rows: [LogRow]

    var body: some View {
        // One point every quarter of an hour is as fine as the screen shows.
        let points = rows.enumerated().filter { $0.offset % 3 == 0 && $0.element.batteryPercent != nil }.map(\.element)
        let start = LocalDay.calendar.startOfDay(for: day.date)
        let end = LocalDay.calendar.startOfDay(for: day.adding(1).date)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Battery charge").font(.headline)
                Spacer()
                if let low = points.compactMap(\.batteryPercent).min(), let high = points.compactMap(\.batteryPercent).max() {
                    Text("\(Int(low)) to \(Int(high)) %").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Chart(points, id: \.time) { row in
                LineMark(x: .value("Time", row.time), y: .value("Charge", row.batteryPercent ?? 0))
                    .foregroundStyle(Color.battery).lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartXScale(domain: start...end)
            .chartYScale(domain: 0...100)
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 6, calendar: LocalDay.calendar)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let time = value.as(Date.self) { Text("\(LocalDay.calendar.component(.hour, from: time))") }
                    }
                }
            }
            .chartYAxis { AxisMarks(values: [0, 50, 100]) }
            .chartYAxisLabel("%")
            .frame(height: 120)
        }
    }
}

private extension EnergyAmounts {
    var stats: EnergyStats {
        EnergyStats(
            solarWh: solar, houseWh: house, boughtWh: bought, fedInWh: fedIn,
            batteryInWh: batteryIn, batteryOutWh: batteryOut, selfSufficiencyPercent: selfSufficiency
        )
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

/// Checked for colour blindness and contrast in both modes. The legend always repeats the values.
private extension Color {
    static let solar = adaptive(light: 0xF2A600, dark: 0xD28E05)
    static let battery = adaptive(light: 0x0B7A3B, dark: 0x008A5A)
    static let grid = adaptive(light: 0x257DE0, dark: 0x338CED)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: 1
            )
        })
    }
}
