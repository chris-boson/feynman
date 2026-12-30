import FeynmanCore
import WidgetKit

struct EnergyEntry: TimelineEntry {
    let date: Date
    let reading: Reading<InverterState>?
    let rod: HeatingRodState?
    /// The inverter didn't answer, so these are the last known values.
    let isStale: Bool
    let isConfigured: Bool
    let showsRod: Bool

    static let example = EnergyEntry(
        date: .now,
        reading: Reading(
            state: InverterState(solarW: 4300, houseW: 1200, gridW: -1300, batteryW: -1700, batteryPercent: 78, batteryCapacityWh: 8760),
            at: .now
        ),
        rod: HeatingRodState(powerW: 600, waterTempC: 58),
        isStale: false,
        isConfigured: true,
        showsRod: true
    )

    static func load(store: SharedStore) async -> EnergyEntry {
        let hosts = store.hosts
        guard hosts.isConfigured else {
            return EnergyEntry(date: .now, reading: nil, rod: nil, isStale: false, isConfigured: false, showsRod: false)
        }
        let showsRod = !hosts.heatingRod.isEmpty
        async let rodState = showsRod ? try? HeatingRodClient(host: hosts.heatingRod).fetchState() : nil
        let client = KostalClient(host: hosts.inverter, password: hosts.password)
        guard let state = try? await client.fetchState() else {
            // The rod's last value too, so that both belong to the time shown.
            return EnergyEntry(
                date: .now, reading: store.lastInverter, rod: store.lastRod,
                isStale: true, isConfigured: true, showsRod: showsRod
            )
        }
        await client.logOut()
        let reading = Reading(state: state, at: .now)
        store.remember(reading)
        var rod = await rodState
        // iOS gives a widget only about half a minute.
        if rod == nil, showsRod, let host = await store.searchRod(timeout: 2) {
            rod = try? await HeatingRodClient(host: host).fetchState()
        }
        if let rod {
            store.remember(rod)
            store.record(rod)
        }
        return EnergyEntry(date: .now, reading: reading, rod: rod, isStale: false, isConfigured: true, showsRod: showsRod)
    }
}
