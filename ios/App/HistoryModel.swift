import FeynmanCore
import Foundation
import Observation

@MainActor @Observable
final class HistoryModel {
    private(set) var days: [LocalDay: EnergyDay] = [:]
    private(set) var firstDay: LocalDay?
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var flows = FlowHistory()
    /// Nil until there are prices.
    private(set) var costs: CostSeries?
    private(set) var fine = FineSeries()
    private(set) var capacity = BatteryCapacity()
    private(set) var panels = PanelHeat()
    /// Counts up whenever there is something new to draw.
    private(set) var revision = 0

    @ObservationIgnored private let history: EnergyHistory?
    @ObservationIgnored private var prices: EnergyPrices
    @ObservationIgnored private var pricing = 0
    @ObservationIgnored private var rod = RodHistory()
    @ObservationIgnored private var stored: [LocalDay: EnergyDay] = [:]
    @ObservationIgnored private var cached: Statistics?
    @ObservationIgnored private var whole: Statistics?
    @ObservationIgnored private var separating = 0
    @ObservationIgnored private var requested: Set<LocalDay> = []

    init(prices: EnergyPrices, fetch: @escaping EnergyHistory.Fetch) {
        self.prices = prices
        history = try? EnergyHistory(directory: .applicationSupportDirectory.appending(path: "energy-days"), fetch: fetch)
    }

    var available: ClosedRange<LocalDay> {
        let today = LocalDay(.now)
        return min(firstDay ?? days.keys.min() ?? today, today)...today
    }

    /// Of all days.
    var wholeStatistics: Statistics {
        let days = days
        if let whole { return whole }
        let result = Statistics(StatisticsPeriod(days: available), from: days)
        whole = result
        return result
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
        // Read again with every build, because a newer one may know more.
        if let file = Bundle.main.url(forResource: "energy-totals", withExtension: "json") { try? await history.importTotals(from: file) }
        await refresh()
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

    /// Keeps today's values up to date until its task is cancelled.
    func followToday() async {
        guard let history else { return }
        while !Task.isCancelled {
            let today = LocalDay(.now)
            let rows = try? await history.rows(of: today)
            if let rows, !Task.isCancelled {
                fine.set(today, rows)
                await refresh()
            }
            // The inverter logs every five minutes.
            try? await Task.sleep(for: .seconds(rows == nil ? 15 : 300))
        }
    }

    /// Loads the ten-minute values of stored days in the background, so that the timeline never waits for them.
    func loadClosely(_ wanted: ClosedRange<LocalDay>) {
        guard let history else { return }
        let today = LocalDay(.now)
        for day in days.keys where wanted.contains(day) && day != today && requested.insert(day).inserted {
            Task {
                if let rows = await history.storedRows(of: day) {
                    fine.set(day, rows)
                    revision += 1
                }
            }
        }
    }

    func send(to target: BackupTarget, with backup: Backup) async throws {
        guard let history else { return }
        try await backup.run(await history.finishedDays, to: target) { await history.storedRows(of: $0) }
    }

    private func refresh() async {
        guard let history else { return }
        let days = await history.days
        guard days != stored else { return }
        stored = days
        firstDay = await history.firstDay
        await separate()
        capacity = BatteryCapacity(await history.discharges())
    }

    /// The inverter counts the heating rod as a part of the house.
    func use(_ rod: RodHistory) async {
        guard !rod.hasSameValues(as: self.rod) else { return }
        self.rod = rod
        await separate()
    }

    private func separate() async {
        guard let history, !stored.isEmpty else { return }
        separating += 1
        let started = separating, rod = rod, stored = stored
        guard let flows = try? await history.timeline(rod: rod) else { return }
        let (days, panels) = await Task.detached(priority: .userInitiated) {
            let sums = Dictionary(flows.days.map { ($0.day, $0.sum) }) { $1 }
            return (stored.mapValues { day in sums[day.day].map { day.separated(from: rod, $0) } ?? day }, PanelHeat(flows, rod: rod))
        }.value
        guard started == separating else { return }
        cached = nil
        whole = nil
        self.days = days
        self.flows = flows
        self.panels = panels
        revision += 1
        await updateCosts()
    }

    func use(_ prices: EnergyPrices) async {
        self.prices = prices
        await updateCosts()
    }

    private func updateCosts() async {
        pricing += 1
        let started = pricing, flows = flows, prices = prices
        let costs = await Task.detached(priority: .userInitiated) { CostSeries(flows, prices) }.value
        // Newer days or prices may have overtaken it.
        if started == pricing { self.costs = costs }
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
