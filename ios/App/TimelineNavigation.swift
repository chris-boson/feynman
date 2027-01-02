import FeynmanCore
import SwiftUI

/// Shortcuts to calendar periods, and steps from one to the next.
struct TimelineNavigation: View {
    let model: TimelineModel
    @State private var picksDate = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                periods
                TimelineLock(model: model)
            }
            steps
        }
    }

    private var periods: some View {
        Picker("Period", selection: Binding { model.span } set: { if let span = $0 { model.show(span) } }) {
            ForEach(StatisticsSpan.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
        }
        .pickerStyle(.segmented)
    }

    private var steps: some View {
        HStack(spacing: 4) {
            step(-1, "Earlier", "chevron.left")
            Spacer(minLength: 0)
            Button { picksDate = true } label: {
                Text(title).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $picksDate) { datePicker }
            Spacer(minLength: 0)
            step(1, "Later", "chevron.right")
            Button("Today") { model.show(.day, around: LocalDay(.now)) }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small).fixedSize()
                .disabled(model.settled == Viewport(LocalDay(.now)...LocalDay(.now)))
        }
    }

    private var title: String {
        if let span = model.span {
            let middle = LocalDay(seconds: model.shown.middle)
            let period = StatisticsPeriod(span, around: middle, available: model.content.available)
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
        let available = model.content.available
        let middle = LocalDay(seconds: model.settled.middle)
        return DatePicker(
            "Day",
            selection: Binding {
                min(max(middle, available.lowerBound), available.upperBound).date
            } set: {
                model.show(.day, around: LocalDay($0))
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
            if first == LocalDay(.now).adding(1) { return "Tomorrow" }
            return first.text(.dateTime.weekday().day().month().year())
        case .week: return "\(first.text(.dateTime.day().month())) – \(last.text(.dateTime.day().month().year()))"
        case .month: return first.text(.dateTime.month(.wide).year())
        case .year: return first.text(.dateTime.year())
        case .all: return "Since \(first.text(.dateTime.day().month().year()))"
        case nil: return Viewport(days).title
        }
    }
}

extension LocalDay {
    func text(_ style: Date.FormatStyle) -> String { date.text(style) }
}

extension Date {
    func text(_ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = LocalDay.calendar.timeZone
        return formatted(style)
    }
}

extension Viewport {
    var title: String {
        let first = Date(timeIntervalSince1970: start), last = Date(timeIntervalSince1970: end)
        let time = Date.FormatStyle.dateTime.hour().minute()
        if span < 86400 * 1.5 {
            if LocalDay(first) != LocalDay(last.addingTimeInterval(-1)) {
                // Without the minutes, so that it fits on one line.
                let hour = Date.FormatStyle.dateTime.day().month().hour()
                return "\(first.text(hour)) – \(last.text(hour))"
            }
            return "\(first.text(.dateTime.weekday().day().month())), \(first.text(time)) – \(last.text(time))"
        }
        // Ending at midnight, a stretch doesn't include the next day.
        return "\(first.text(.dateTime.day().month().year())) – \(last.addingTimeInterval(-60).text(.dateTime.day().month().year()))"
    }
}
