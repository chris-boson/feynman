import Foundation

/// Asks every address of the home network at once whether it is the device that is looked for.
/// iOS allows searching by broadcast only with Apple's special permission.
public enum HomeNetworkSearch {
    private static let atOnce = 64

    /// - Parameter host: an address that just answered, so the phone is known to be at home.
    public static func find(near host: String, port: String = "", matches: @escaping @Sendable (String) async -> Bool) async -> String? {
        var waiting = candidates(near: host, port: port)[...]
        return await withTaskGroup(of: String?.self) { group in
            func askNext() {
                guard let host = waiting.popFirst() else { return }
                group.addTask { await matches(host) ? host : nil }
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

    static func candidates(near host: String, port: String = "") -> [String] {
        let parts = (host.split(separator: ":").first ?? "").split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) else { return [] }
        let network = parts.dropLast().joined(separator: ".")
        return (1...254).map { "\(network).\($0)\(port)" }
    }

    /// Only simulated devices have a port in their address.
    static func port(of host: String) -> String { host.split(separator: ":").dropFirst().first.map { ":\($0)" } ?? "" }
}
