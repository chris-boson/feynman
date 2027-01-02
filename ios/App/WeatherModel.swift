import FeynmanCore
import Foundation
import Observation

/// The blinds' weather station, now and in the past.
@MainActor @Observable
final class WeatherModel: TimelineContent {
    /// In the order of the charts.
    static let metrics: [WeatherMetric] = [.temperature, .wind, .light, .rain]
    static let archivedMetrics: [WeatherMetric] = [.temperature, .wind, .rainfall]
    /// Always the same number, because each has its own axis.
    static let charts = metrics + [.rainfall]
    private(set) var latest: Reading<WeatherSample>?
    private(set) var levels = AirLevels()
    /// What the weather models say about the area, up to some days ahead.
    private(set) var archived = AirLevels()
    private(set) var archiveRevision = 0
    private(set) var archiveError: String?
    private(set) var error: String?
    private(set) var historyError: String?
    private(set) var isLoading = false
    /// Counts up whenever there is something new to draw.
    private(set) var revision = 0
    /// Nil for a build that doesn't know the hub's weather access.
    let access: WeatherAccess?
    var isAvailable: Bool { access != nil || levels.first != nil }

    @ObservationIgnored private let archive: WeatherArchive?
    @ObservationIgnored private var archiveStart: Double?
    @ObservationIgnored private let openingArchive: Task<WeatherArchiveHistory?, Never>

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
        #if DEBUG
        archive = isSimulated ? DebugLaunch.weatherArchive : seed?.place.map { WeatherArchive(place: $0) }
        #else
        archive = seed?.place.map { WeatherArchive(place: $0) }
        #endif
        openingArchive = Task.detached(priority: .userInitiated) {
            try? WeatherArchiveHistory(directory: .applicationSupportDirectory.appending(path: isSimulated ? "weather-archive-simulated" : "weather-archive"))
        }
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

    /// Comes from the internet, so it also works away from home.
    /// - Parameter start: from when on others need it too.
    func loadArchive(since start: Double? = nil) async {
        archiveStart = [archiveStart, start].compactMap { $0 }.min()
        guard let archive, let history = await openingArchive.value else { return }
        let station = await opening.value?.levels.first
        guard let first = [archiveStart, station].compactMap({ $0 }).min() else { return }
        show(archived: await history.levels)
        do {
            if try await history.update(from: archive, since: first) {
                show(archived: await history.levels)
            }
            archiveError = nil
        } catch {
            guard !Task.isCancelled else { return }
            archiveError = "No newer values from the weather archive."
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

    private func show(archived levels: AirLevels) {
        archived = levels
        archiveRevision += 1
        revision += 1
    }

    private func show(_ levels: AirLevels) {
        self.levels = levels
        revision += 1
    }

    var available: ClosedRange<LocalDay> {
        let today = LocalDay(.now)
        let last = archived.end.map { LocalDay(seconds: $0 - 1) } ?? today
        return min(levels.first.map { LocalDay(seconds: $0) } ?? today, today)...max(today, last)
    }

    func prepare(_ viewport: Viewport) {}

    func scale(_ viewport: Viewport) -> TimelineScale {
        TimelineScale(unit: "weather", ranges: Self.charts.map { metric in
            if metric == .rainfall { return metric.scale(0, archived.rainfall(in: viewport).map(\.millimetres).max() ?? 0) }
            let known = levels.points(metric, in: viewport).filter { $0.mean != nil }
            let others = Self.archivedMetrics.contains(metric) ? archived.points(metric, in: viewport).compactMap(\.mean) : []
            return metric.scale((known.map(\.low) + others).min() ?? 0, (known.map(\.high) + others).max() ?? 0)
        })
    }

    /// Both the station's and the archive's values are cut into the same stretches, and only the archive goes past today.
    func place(at time: Double, in viewport: Viewport) -> Double? {
        let known = (levels.points(Self.metrics[0], in: viewport) + archived.points(Self.metrics[0], in: viewport)).filter { $0.mean != nil }
        return known.min { abs($0.time - time) < abs($1.time - time) }?.time
    }

    /// - Parameter time: a selected place.
    func point(_ metric: WeatherMetric, at time: Double, in viewport: Viewport) -> AirPoint? {
        levels.points(metric, in: viewport).first { abs($0.time - time) < 1 }
    }

    func archivedValue(_ metric: WeatherMetric, at time: Double, in viewport: Viewport) -> Double? {
        if metric == .rainfall { return archived.rainfall(in: viewport).first { abs($0.time - time) < 1 }?.millimetres }
        return archived.points(metric, in: viewport).first { abs($0.time - time) < 1 }?.mean
    }
}
