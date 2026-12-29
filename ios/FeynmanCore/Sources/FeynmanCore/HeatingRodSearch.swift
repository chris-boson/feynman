import Foundation

/// Finds the heating rod again after the router gave it a new address, by asking every address in the home network.
/// iOS allows searching by broadcast only with Apple's special permission.
public enum HeatingRodSearch {
    private static let atOnce = 64

    /// - Parameter inverter: an address that just answered, so the phone is known to be at home.
    public static func find(
        lastKnown rod: String, inverter: String, timeout: TimeInterval = 3, send: @escaping HTTPSend = HTTP.live
    ) async -> String? {
        var waiting = candidates(rod: rod, inverter: inverter)[...]
        return await withTaskGroup(of: String?.self) { group in
            func askNext() {
                guard let host = waiting.popFirst() else { return }
                group.addTask {
                    let client = HeatingRodClient(host: host, timeout: timeout, attempts: 1, send: send)
                    return (try? await client.fetchState()) == nil ? nil : host
                }
            }
            for _ in 0..<atOnce { askNext() }
            while let found = await group.next() {
                if let found {
                    group.cancelAll()
                    return found
                }
                askNext()
            }
            return nil
        }
    }

    static func candidates(rod: String, inverter: String) -> [String] {
        let port = rod.split(separator: ":").dropFirst().first.map { ":\($0)" } ?? ""
        guard let network = network(of: inverter) ?? network(of: rod) else { return [] }
        return (1...254).map { "\(network).\($0)\(port)" }.filter { $0 != inverter }
    }

    private static func network(of host: String) -> String? {
        let parts = (host.split(separator: ":").first ?? "").split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { return nil }
        return parts.dropLast().joined(separator: ".")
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
