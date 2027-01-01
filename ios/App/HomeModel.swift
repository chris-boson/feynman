import FeynmanCore
import Foundation
import Observation
import WidgetKit

@MainActor @Observable
final class HomeModel {
    private(set) var hosts: DeviceHosts
    private(set) var inverter: Reading<InverterState>?
    private(set) var inverterError: String?
    private(set) var rod: Reading<HeatingRodState>?
    private(set) var rodError: String?

    @ObservationIgnored let backup = BackupModel()
    @ObservationIgnored let car: CarModel
    @ObservationIgnored let boiler: BoilerModel
    @ObservationIgnored let oil = OilModel()
    @ObservationIgnored let rodHistory = RodModel()
    @ObservationIgnored let router = RouterModel()
    @ObservationIgnored let decos = DecoModel()
    @ObservationIgnored let weather = WeatherModel()
    @ObservationIgnored private let store: SharedStore
    @ObservationIgnored private var kostal: KostalClient
    @ObservationIgnored private var heatingRod: HeatingRodClient?
    // Results of requests sent before the settings changed must not be shown.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isSearchingRod = false

    @ObservationIgnored private(set) lazy var history = HistoryModel(prices: store.prices) { [weak self] first, last in
        guard let client = await self?.kostal else { throw CancellationError() }
        return try await client.fetchLog(from: first, to: last)
    }

    init(store: SharedStore) {
        let hosts = store.hosts
        self.store = store
        car = CarModel(store: store)
        boiler = BoilerModel(store: store)
        self.hosts = hosts
        inverter = store.lastInverter
        kostal = KostalClient(host: hosts.inverter, password: hosts.password)
        heatingRod = Self.rodClient(hosts)
    }

    var now: EnergyNow? {
        inverter.map { EnergyNow(inverter: $0.state, rodW: rodError == nil ? rod?.state.powerW : nil) }
    }

    /// The inverter answers only at home, so other networks can't pose as it.
    var isAtHome: Bool { inverterError == nil && inverter.map { $0.at.timeIntervalSinceNow > -60 } ?? false }

    /// Runs until its task is cancelled.
    func poll() async {
        while !Task.isCancelled {
            if hosts.isConfigured { await refresh() }
            try? await Task.sleep(for: .seconds(5))
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    func refresh() async {
        async let inverterDone: Void = refreshInverter()
        async let rodDone: Void = refreshRod()
        _ = await (inverterDone, rodDone)
    }

    /// Returns false if the password couldn't be stored.
    func save(_ hosts: DeviceHosts) -> Bool {
        let saved = store.save(hosts)
        if hosts.inverter != self.hosts.inverter {
            store.forgetReading()
            inverter = nil
        }
        if hosts.heatingRod != self.hosts.heatingRod { store.forgetRod() }
        generation += 1
        self.hosts = store.hosts
        inverterError = nil
        rod = nil
        rodError = nil
        kostal = KostalClient(host: self.hosts.inverter, password: self.hosts.password)
        heatingRod = Self.rodClient(self.hosts)
        WidgetCenter.shared.reloadAllTimelines()
        return saved
    }

    func save(_ prices: EnergyPrices) {
        guard prices != store.prices else { return }
        store.prices = prices
        Task { await history.use(prices) }
    }

    private func refreshInverter() async {
        let started = generation
        do {
            let state = try await kostal.fetchState()
            guard started == generation else { return }
            let reading = Reading(state: state, at: .now)
            inverter = reading
            inverterError = nil
            store.remember(reading)
        } catch is CancellationError {
        } catch {
            guard started == generation, inverter?.isCurrent() != true else { return }
            inverterError = error.localizedDescription
        }
    }

    private func refreshRod() async {
        guard let heatingRod else { return }
        let started = generation
        do {
            let state = try await heatingRod.fetchState()
            guard started == generation else { return }
            rod = Reading(state: state, at: .now)
            rodError = nil
            store.remember(state)
            store.record(state)
        } catch is CancellationError {
        } catch {
            guard started == generation, rod?.isCurrent() != true else { return }
            if !isSearchingRod { rodError = error.localizedDescription }
            // Only an answer from the inverter shows that the phone is at home.
            if inverter?.isCurrent() == true { Task { await searchRod() } }
        }
    }

    private func searchRod() async {
        guard !isSearchingRod else { return }
        isSearchingRod = true
        defer { isSearchingRod = false }
        let started = generation
        // The widget may have found it already.
        if store.hosts.heatingRod == hosts.heatingRod { _ = await store.searchRod() }
        let found = store.hosts
        guard started == generation, found.heatingRod != hosts.heatingRod else { return }
        hosts = found
        heatingRod = Self.rodClient(found)
        await refreshRod()
    }

    private static func rodClient(_ hosts: DeviceHosts) -> HeatingRodClient? {
        hosts.heatingRod.isEmpty ? nil : HeatingRodClient(host: hosts.heatingRod)
    }
}
