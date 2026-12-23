import FeynmanCore
import WidgetKit

struct EnergyEntry: TimelineEntry {
    let date: Date
    let reading: Reading<InverterState>?
    /// The inverter didn't answer, so these are the last known values.
    let isStale: Bool
    let isConfigured: Bool

    static let example = EnergyEntry(
        date: .now,
        reading: Reading(
            state: InverterState(solarW: 4300, houseW: 1200, gridW: -1300, batteryW: -1700, batteryPercent: 78, batteryCapacityWh: 8760),
            at: .now
        ),
        isStale: false,
        isConfigured: true
    )

    static func load(store: SharedStore) async -> EnergyEntry {
        let hosts = store.hosts
        guard hosts.isConfigured else {
            return EnergyEntry(date: .now, reading: nil, isStale: false, isConfigured: false)
        }
        let client = KostalClient(host: hosts.inverter, password: hosts.password)
        guard let state = try? await client.fetchState() else {
            return EnergyEntry(date: .now, reading: store.lastInverter, isStale: true, isConfigured: true)
        }
        await client.logOut()
        let reading = Reading(state: state, at: .now)
        store.remember(reading)
        return EnergyEntry(date: .now, reading: reading, isStale: false, isConfigured: true)
    }
}
