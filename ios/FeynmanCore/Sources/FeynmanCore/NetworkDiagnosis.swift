import Foundation

/// Where a problem at home most likely is.
public enum NetworkDiagnosis: Equatable, Sendable {
    case checking
    case notHome
    case router
    /// Everything works, but the router isn't where the app looks for it.
    case routerAddress
    case internet
    case devices([String])
    case fine

    /// Nil stands for not known yet, and for the internet also for a phone without Wi-Fi.
    public init(devices: [(name: String, isAnswering: Bool?)], router: Bool?, internet: Bool?) {
        // Other networks have routers too, often at the same address.
        let isHome = devices.contains { $0.isAnswering == true } || devices.isEmpty && router == true
        let isOpen = router == nil || devices.contains { $0.isAnswering == nil }
        let missing = devices.filter { $0.isAnswering == false }.map(\.name)
        if !isHome {
            self = isOpen ? .checking : .notHome
        } else if router == false, internet != true {
            // With internet, only the router's address is wrong.
            self = .router
        } else if internet == false {
            self = .internet
        } else if !missing.isEmpty {
            self = .devices(missing)
        } else if router == false {
            self = .routerAddress
        } else {
            self = isOpen ? .checking : .fine
        }
    }
}

extension HomeNetworkSearch {
    /// A guess: most routers take the first address of their network.
    public static func router(near host: String) -> String? { candidates(near: host).first }
}

extension SharedStore {
    /// Empty for the usual address.
    public var routerHost: String {
        get { text("routerHost") }
        nonmutating set { set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), "routerHost") }
    }

    /// When each device last answered, by its name in the code.
    public var lastAnswers: [String: Date] {
        get { dates("lastAnswers") }
        nonmutating set { set(newValue, "lastAnswers") }
    }

    /// When the app found a device at another address than before.
    public private(set) var moves: [String: Date] {
        get { dates("deviceMoves") }
        nonmutating set { set(newValue, "deviceMoves") }
    }

    public func noteMove(_ device: String, at time: Date = .now) { moves[device] = time }
}
