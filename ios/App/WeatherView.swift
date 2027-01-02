import FeynmanCore
import SwiftUI

/// The blinds' weather station below their controls.
struct WeatherSection: View {
    let weather: WeatherModel
    @State private var model: TimelineModel
    @Environment(\.scenePhase) private var scenePhase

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
        .task(id: scenePhase) { if scenePhase == .active { await weather.loadArchive() } }
        .background { TimelineRefresher(model: model, revision: { weather.revision }) }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(selectedTime ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            ForEach(Array(WeatherModel.charts.enumerated()), id: \.element) { lane, metric in
                if metric != .rainfall || weather.archived.first != nil { graph(metric, lane) }
            }
        }
        .sensoryFeedback(.selection, trigger: model.selection)
    }

    private func graph(_ metric: WeatherMetric, _ lane: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(metric.name).font(.headline).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 8)
                if metric != .rainfall {
                    Text(value(metric)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            if let archived = archived(metric) { archiveLegend(metric, archived) }
            TimelineChart(model: model, lane: lane, height: [.rain, .rainfall].contains(metric) ? 84 : 138) { viewport, _ in
                WeatherDrawing(
                    points: metric == .rainfall ? [] : weather.levels.points(metric, in: viewport),
                    archived: [.temperature, .wind].contains(metric) ? weather.archived.points(metric, in: viewport) : [],
                    rainfall: metric == .rainfall ? weather.archived.rainfall(in: viewport) : [],
                    forecastEnd: WeatherModel.archivedMetrics.contains(metric) ? weather.archived.end : nil, metric: metric, selection: model.selection
                )
            }
            .accessibilityElement()
            .accessibilityLabel("\(metric.name) timeline, \(model.shown.title)")
            .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
        }
    }

    /// Nil where the archive has no such values.
    private func archived(_ metric: WeatherMetric) -> String? {
        guard WeatherModel.archivedMetrics.contains(metric), weather.archived.first != nil else { return nil }
        if let time = shownSelection { return weather.archivedValue(metric, at: time, in: model.shown).map(metric.text) ?? "No value" }
        if metric == .rainfall { return weather.archived.totalRainfall(in: model.shown).map(metric.text) ?? "–" }
        guard let summary = weather.archived.summary(metric, in: model.shown) else { return "–" }
        return metric == .wind ? "Up to \(metric.text(summary.high))" : "\(metric.text(summary.low)) to \(metric.text(summary.high))"
    }

    private func archiveLegend(_ metric: WeatherMetric, _ value: String) -> some View {
        HStack(spacing: 6) {
            if metric != .rainfall {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 4))
                    path.addLine(to: CGPoint(x: 20, y: 4))
                }
                .stroke(WeatherDrawing.archiveColor, style: WeatherDrawing.archiveLine)
                .frame(width: 20, height: 8)
                .accessibilityHidden(true)
            }
            Text(metric == .wind ? "Archive and forecast, gusts" : "Archive and forecast")
            Spacer(minLength: 8)
            Text(value).monospacedDigit()
        }
        .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private func value(_ metric: WeatherMetric) -> String {
        if let time = shownSelection {
            guard let point = weather.point(metric, at: time, in: model.shown), let mean = point.mean else { return time > Date.now.timeIntervalSince1970 ? "" : "No value" }
            if metric == .rain { return point.high > point.low ? "Rain at times" : metric.text(mean) }
            return metric.text(mean) + (point.high > point.low ? " (\(metric.text(point.low)) to \(metric.text(point.high)))" : "")
        }
        guard let summary = weather.levels.summary(metric, in: model.shown) else { return "–" }
        switch metric {
        case .rain: return summary.high > 0 ? "\(Format.percent(summary.mean * 100)) of the time" : "None"
        case .wind: return "Up to \(metric.text(summary.high))"
        case .light: return "Up to \(metric.text(summary.high))"
        case .temperature: return "\(metric.text(summary.low)) to \(metric.text(summary.high))"
        case .rainfall: return ""
        }
    }

    private var selectedTime: String? {
        guard let time = shownSelection else { return nil }
        let date = Date(timeIntervalSince1970: time)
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
            if weather.archived.first != nil {
                Text("The dashed lines, the rainfall and the forecast are from [Open-Meteo](https://open-meteo.com). They are calculated for the area with weather models, so they can differ from your station by some degrees, and the gusts are often much stronger. Snow counts as the rain it would melt to. Over longer times, both lines show averages.")
            }
            if let error = weather.archiveError { Text(error) }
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
    static let archiveColor = Color.primary.opacity(0.65), archiveLine = StrokeStyle(lineWidth: 1.5, lineJoin: .round, dash: [4, 3])

    let points: [AirPoint]
    let archived: [AirPoint]
    let rainfall: [(time: Double, length: Double, millimetres: Double)]
    /// Nil where there is no forecast.
    let forecastEnd: Double?
    let metric: WeatherMetric
    let selection: Double?

    var unit: String { metric.unit }

    func ticks(_ range: ClosedRange<Double>) -> [TimelineTickMark] {
        metric.ticks(range).map { TimelineTickMark(position: $0, value: metric == .rain ? $0 * 100 : $0) }
    }

    func draw(_ context: GraphicsContext, _ plot: TimelinePlot) {
        for bar in rainfall where bar.millimetres > 0 {
            let left = plot.x(bar.time - bar.length / 2), right = plot.x(bar.time + bar.length / 2), top = plot.y(bar.millimetres)
            context.fill(Path(CGRect(x: left, y: top, width: right - left, height: plot.area.maxY - top)), with: .color(.charging))
        }
        // After the rain's bars, which would cover its name.
        drawForecast(context, plot)
        context.drawCurve(points, plot, metric == .rain ? .charging : .discharging) { plot.y($0) }
        for run in archived.split(whereSeparator: { $0.mean == nil }) {
            var line = Path()
            line.addLines(run.map { CGPoint(x: plot.x($0.time), y: plot.y($0.mean!)) })
            context.stroke(line, with: .color(Self.archiveColor), style: Self.archiveLine)
        }
        context.drawSelection(selection, plot)
    }

    /// A shade from now on.
    private func drawForecast(_ context: GraphicsContext, _ plot: TimelinePlot) {
        let now = Date.now.timeIntervalSince1970
        guard let forecastEnd, forecastEnd > now, plot.viewport.end > now else { return }
        let left = max(plot.area.minX, plot.x(now)), right = min(plot.area.maxX, plot.x(forecastEnd))
        guard right > left else { return }
        context.fill(Path(CGRect(x: left, y: plot.area.minY, width: right - left, height: plot.area.height)), with: .color(.primary.opacity(0.07)))
        let label = context.resolve(Text("Forecast").font(.system(size: 10)).foregroundStyle(Color.secondary))
        if label.measure(in: plot.area.size).width + 8 < right - left { context.draw(label, at: CGPoint(x: left + 4, y: plot.area.minY + 2), anchor: .topLeading) }
    }
}

private extension WeatherMetric {
    var name: String {
        switch self {
        case .wind: "Wind"
        case .light: "Light"
        case .temperature: "Temperature outside"
        case .rain: "Rain"
        case .rainfall: "Rainfall"
        }
    }

    var icon: String {
        switch self {
        case .wind: "wind"
        case .light: "sun.max"
        case .temperature: "thermometer.medium"
        case .rain, .rainfall: "cloud.rain"
        }
    }

    var unit: String {
        switch self {
        case .wind: "m/s"
        case .light: "kLx"
        case .temperature: "°C"
        case .rain: "%"
        case .rainfall: "mm"
        }
    }

    func text(_ value: Double) -> String {
        switch self {
        case .wind, .temperature, .rainfall: "\(String(format: "%.1f", value)) \(unit)"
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
        case .rainfall: nil
        }
    }
}
