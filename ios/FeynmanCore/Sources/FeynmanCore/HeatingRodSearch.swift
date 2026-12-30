import Foundation

/// Finds the heating rod again after the router gave it a new address.
public enum HeatingRodSearch {
    /// - Parameter inverter: an address that just answered, so the phone is known to be at home.
    public static func find(
        lastKnown rod: String, inverter: String, timeout: TimeInterval = 3, send: @escaping HTTPSend = HTTP.live
    ) async -> String? {
        await HomeNetworkSearch.find(near: inverter, port: HomeNetworkSearch.port(of: rod)) { host in
            (try? await HeatingRodClient(host: host, timeout: timeout, attempts: 1, send: send).fetchState()) != nil
        }
    }
}

extension SharedStore {
    /// Searches at most every ten minutes, because the rod may just be switched off. Remembers the address it finds.
    public func searchRod(timeout: TimeInterval = 3, now: Date = .now, send: @escaping HTTPSend = HTTP.live) async -> String? {
        let hosts = hosts
        guard hosts.isConfigured, !hosts.heatingRod.isEmpty, beginRodSearch(at: now) else { return nil }
        let found = await HeatingRodSearch.find(lastKnown: hosts.heatingRod, inverter: hosts.inverter, timeout: timeout, send: send)
        // Someone may have changed the settings in the meantime.
        guard let found, self.hosts.heatingRod == hosts.heatingRod else { return nil }
        rodMoved(to: found)
        return found
    }
}
