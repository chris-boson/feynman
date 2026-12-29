import FeynmanCore
import Foundation
import Observation

@MainActor @Observable
final class HistoryModel {
    private(set) var days: [LocalDay: EnergyDay] = [:]
    private(set) var firstDay: LocalDay?
    private(set) var isLoading = false
    private(set) var error: String?
    /// The log of the day being looked at.
    private(set) var rows: (day: LocalDay, rows: [LogRow])?

    @ObservationIgnored private let history: EnergyHistory?
    @ObservationIgnored private var cached: Statistics?

    init(fetch: @escaping EnergyHistory.Fetch) {
        history = try? EnergyHistory(directory: .applicationSupportDirectory.appending(path: "energy-days"), fetch: fetch)
    }

    var available: ClosedRange<LocalDay> {
        let today = LocalDay(.now)
        return min(firstDay ?? days.keys.min() ?? today, today)...today
    }

    func statistics(for period: StatisticsPeriod) -> Statistics {
        let days = days
        if let cached, cached.period == period { return cached }
        let result = Statistics(period, from: days)
        cached = result
        return result
    }

    /// Copies the inverter's log week by week, newest first, until its task is cancelled.
    func run() async {
        guard let history else { return }
        await importBundledDays(history)
        await refresh()
        _ = try? await history.rows(of: LocalDay(.now))
        while !Task.isCancelled {
            var pause = Duration.seconds(2)
            do {
                isLoading = true
                let more = try await history.loadMore()
                error = nil
                isLoading = more
                if !more { pause = .seconds(30 * 60) }
            } catch {
                isLoading = false
                if !Task.isCancelled { self.error = error.localizedDescription }
                pause = .seconds(60)
            }
            await refresh()
            try? await Task.sleep(for: pause)
        }
    }

    /// Loads one day's log, and keeps today's up to date, until its task is cancelled.
    func follow(_ day: LocalDay) async {
        guard let history else { return }
        while !Task.isCancelled {
            if let loaded = try? await history.rows(of: day), !Task.isCancelled {
                rows = (day, loaded)
                await refresh()
            }
            let isLoaded = rows?.day == day
            if isLoaded, day != LocalDay(.now) { return }
            // The inverter logs every five minutes.
            try? await Task.sleep(for: .seconds(isLoaded ? 300 : 15))
        }
    }

    private func refresh() async {
        guard let history else { return }
        let days = await history.days
        guard days != self.days else { return }
        cached = nil
        self.days = days
        firstDay = await history.firstDay
    }

    /// A build can bring the days that the web version already downloaded (see ios/bundle-history.mjs).
    private func importBundledDays(_ history: EnergyHistory) async {
        let key = "importedHistory"
        guard !UserDefaults.standard.bool(forKey: key),
              let file = Bundle.main.url(forResource: "energy-history", withExtension: "json") else { return }
        do {
            try await history.importDays(from: file)
            UserDefaults.standard.set(true, forKey: key)
        } catch {
            // The inverter still has these days, so they are downloaded instead.
        }
    }
}
