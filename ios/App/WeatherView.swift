import FeynmanCore
import SwiftUI

/// The blinds' weather station below their controls.
struct WeatherSection: View {
    let weather: WeatherModel
    @State private var model: TimelineModel

    init(weather: WeatherModel) {
        self.weather = weather
        _model = State(initialValue: TimelineModel(weather, span: .day))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Weather station").font(.title2.bold()).padding(.top, 8)
            if weather.access != nil { WeatherNow(reading: weather.latest, error: weather.error).card() }
            TimelineNavigation(model: model).card().pinnedToTop()
            chart.card()
            note.font(.footnote).foregroundStyle(.secondary)
        }
        .onAppear { model.refresh() }
        .background { TimelineRefresher(model: model, revision: { weather.revision }) }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(selectedTime ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            ForEach(Array(WeatherModel.metrics.enumerated()), id: \.element) { lane, metric in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(metric.name).font(.headline).lineLimit(1).layoutPriority(1)
                        Spacer(minLength: 8)
                        Text(value(metric)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    }
                    TimelineChart(model: model, lane: lane, height: metric == .rain ? 84 : 138) { viewport, _ in
                        WeatherDrawing(points: weather.levels.points(metric, in: viewport), metric: metric, selection: model.selection)
                    }
                    .accessibilityElement()
                    .accessibilityLabel("\(metric.name) timeline, \(model.shown.title)")
                    .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: model.selection)
    }

    private func value(_ metric: WeatherMetric) -> String {
        if let time = shownSelection, let point = weather.point(metric, at: time, in: model.shown) {
            guard let mean = point.mean else { return "No value" }
            if metric == .rain { return point.high > point.low ? "Rain at times" : metric.text(mean) }
            return metric.text(mean) + (point.high > point.low ? " (\(metric.text(point.low)) to \(metric.text(point.high)))" : "")
        }
        guard let summary = weather.levels.summary(metric, in: model.shown) else { return "–" }
        switch metric {
        case .rain: return summary.high > 0 ? "\(Format.percent(summary.mean * 100)) of the time" : "None"
        case .wind: return "Up to \(metric.text(summary.high))"
        case .light: return "Up to \(metric.text(summary.high))"
        case .temperature: return "\(metric.text(summary.low)) to \(metric.text(summary.high))"
        }
    }

    private var selectedTime: String? {
        guard let time = shownSelection, let point = weather.point(WeatherModel.metrics[0], at: time, in: model.shown) else { return nil }
        let date = Date(timeIntervalSince1970: point.time)
        let isDay = model.shown.span > 16 * 86400, isWeek = model.shown.span > 400 * 86400
        return isWeek ? "Week around \(date.text(.dateTime.day().month().year()))"
            : date.text(isDay ? .dateTime.weekday().day().month().year() : .dateTime.weekday().day().month().hour().minute())
    }

    private var shownSelection: Double? { model.selection.flatMap { (model.shown.start...model.shown.end).contains($0) ? $0 : nil } }

    private var note: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = weather.historyError {
                Label("No newer values. \(error)", systemImage: "wifi.exclamationmark")
            } else if weather.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading newer values")
                }
            }
            Text("The wind is the strongest in each quarter of an hour, or in each hour for values older than a week. The light sensor ends at 100 kLx. In the sun, the temperature is probably too high.")
        }
    }
}

private struct WeatherNow: View {
    let reading: Reading<WeatherSample>?
    let error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let sample = reading?.state {
                ForEach(WeatherModel.metrics, id: \.self) { metric in
                    HStack {
                        Image(systemName: metric.icon).foregroundStyle(.secondary).frame(width: 28)
                        Text(metric.name)
                        Spacer()
                        Text(metric.value(in: sample).map(metric.text) ?? "–").fontWeight(.semibold).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            } else if error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
            if let error {
                Label((reading.map { "Values from \($0.at.formatted(date: .omitted, time: .shortened)). " } ?? "") + error, systemImage: "wifi.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
        .opacity(error != nil && reading != nil ? 0.6 : 1)
    }
}

private struct WeatherDrawing: TimelineDrawing {
    let points: [AirPoint]
    let metric: WeatherMetric
    let selection: Double?

    var unit: String { metric.unit }

    func ticks(_ range: ClosedRange<Double>) -> [TimelineTickMark] {
        metric.ticks(range).map { TimelineTickMark(position: $0, value: metric == .rain ? $0 * 100 : $0) }
    }

    func draw(_ context: GraphicsContext, _ plot: TimelinePlot) {
        context.drawCurve(points, plot, metric == .rain ? .charging : .discharging) { plot.y($0) }
        context.drawSelection(selection, plot)
    }
}

private extension WeatherMetric {
    var name: String {
        switch self {
        case .wind: "Wind"
        case .light: "Light"
        case .temperature: "Temperature outside"
        case .rain: "Rain"
        }
    }

    var icon: String {
        switch self {
        case .wind: "wind"
        case .light: "sun.max"
        case .temperature: "thermometer.medium"
        case .rain: "cloud.rain"
        }
    }

    var unit: String {
        switch self {
        case .wind: "m/s"
        case .light: "kLx"
        case .temperature: "°C"
        case .rain: "%"
        }
    }

    func text(_ value: Double) -> String {
        switch self {
        case .wind, .temperature: "\(String(format: "%.1f", value)) \(unit)"
        case .light: value >= 100 ? "100 kLx or more" : "\(value < 10 ? String(format: "%.1f", value) : "\(Int(value.rounded()))") kLx"
        case .rain: value >= 0.5 ? "Yes" : "No"
        }
    }

    func value(in sample: WeatherSample) -> Double? {
        switch self {
        case .wind: sample.wind
        case .light: sample.light
        case .temperature: sample.temperature
        case .rain: sample.isRaining.map { $0 ? 1 : 0 }
        }
    }
}
