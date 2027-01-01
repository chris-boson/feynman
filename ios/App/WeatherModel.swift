import FeynmanCore
import Foundation
import Observation

/// The blinds' weather station, now and in the past.
@MainActor @Observable
final class WeatherModel: TimelineContent {
    /// In the order of the charts.
    static let metrics: [WeatherMetric] = [.temperature, .wind, .light, .rain]
    private(set) var latest: Reading<WeatherSample>?
    private(set) var levels = AirLevels()
    private(set) var error: String?
    private(set) var historyError: String?
    private(set) var isLoading = false
    /// Counts up whenever there is something new to draw.
    private(set) var revision = 0
    /// Nil for a build that doesn't know the hub's weather access.
    let access: WeatherAccess?
    var isAvailable: Bool { access != nil || levels.first != nil }

    /// Reading a year of values would hold up the app's start.
    @ObservationIgnored private let opening: Task<WeatherHistory?, Never>

    init() {
        #if DEBUG
        let simulated = DebugLaunch.weatherAccess
        #else
        let simulated: WeatherAccess? = nil
        #endif
        let seed = WeatherSeed.bundled()
        access = simulated ?? seed?.access
        let isSimulated = simulated != nil
        opening = Task.detached(priority: .userInitiated) {
            let directory = URL.applicationSupportDirectory.appending(path: isSimulated ? "weather-simulated" : "weather-values")
            return try? WeatherHistory(directory: directory) { isSimulated ? [] : seed?.samples ?? [] }
        }
    }

    /// Runs until its task is cancelled.
    /// - Parameter isBusy: whether the blinds need the hub for themselves.
    func run(host: String, isBusy: () -> Bool) async {
        let history = await opening.value
        if let history { show(await history.levels) }
        guard let access else { return }
        let station = WeatherStation(host: host, access: access)
        var round = 0
        while !Task.isCancelled {
            if !isBusy() {
                await readNow(station)
                // A few seconds later, so that the blinds come first when the tab opens.
                if round > 0, let history { await update(history, station) }
                round += 1
            }
            try? await Task.sleep(for: .seconds(round == 1 ? 5 : 15))
        }
    }

    func send(to target: BackupTarget, with backup: Backup) async throws {
        guard let values = await opening.value?.measured else { return }
        try await backup.run(weather: values, to: target)
    }

    private func readNow(_ station: WeatherStation) async {
        do {
            guard let sample = try await station.read(.now).last, !Task.isCancelled else { return }
            latest = Reading(state: sample, at: .now)
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    private func update(_ history: WeatherHistory, _ station: WeatherStation) async {
        isLoading = true
        defer { isLoading = false }
        do {
            if try await history.update(from: station) { show(await history.levels) }
            historyError = nil
        } catch {
            guard !Task.isCancelled else { return }
            historyError = error.localizedDescription
        }
    }

    private func show(_ levels: AirLevels) {
        self.levels = levels
        revision += 1
    }

    var available: ClosedRange<LocalDay> {
        let today = LocalDay(.now)
        return min(levels.first.map { LocalDay(seconds: $0) } ?? today, today)...today
    }

    func prepare(_ viewport: Viewport) {}

    func scale(_ viewport: Viewport) -> TimelineScale {
        TimelineScale(unit: "weather", ranges: Self.metrics.map { metric in
            let known = levels.points(metric, in: viewport).filter { $0.mean != nil }
            return metric.scale(known.map(\.low).min() ?? 0, known.map(\.high).max() ?? 0)
        })
    }

    /// All of them are measured at the same times.
    func place(at time: Double, in viewport: Viewport) -> Double? { point(Self.metrics[0], at: time, in: viewport)?.time }

    func point(_ metric: WeatherMetric, at time: Double, in viewport: Viewport) -> AirPoint? {
        levels.points(metric, in: viewport).min { abs($0.time - time) < abs($1.time - time) }
    }
}
