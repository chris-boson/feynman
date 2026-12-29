import Foundation
import Security

public struct DeviceHosts: Equatable, Sendable {
    public var inverter: String
    public var password: String
    public var heatingRod: String
    public var blinds: String

    public init(inverter: String = "", password: String = "", heatingRod: String = "", blinds: String = "") {
        self.inverter = inverter
        self.password = password
        self.heatingRod = heatingRod
        self.blinds = blinds
    }

    public var isConfigured: Bool { !inverter.isEmpty }
}

/// Settings and the last reading, shared between the app and its widget through an app group.
public struct SharedStore {
    private let defaults: UserDefaults
    private let keychainGroup: String?

    public init(defaults: UserDefaults, keychainGroup: String? = nil) {
        self.defaults = defaults
        self.keychainGroup = keychainGroup
    }

    /// The group id is set per build in Info.plist, because it depends on the bundle id.
    public static let shared: SharedStore = {
        let group = Bundle.main.object(forInfoDictionaryKey: "FeynmanAppGroup") as? String
        let defaults = group.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        return SharedStore(defaults: defaults, keychainGroup: group)
    }()

    public var hosts: DeviceHosts {
        DeviceHosts(
            inverter: defaults.string(forKey: "inverterHost") ?? "",
            password: readPassword(),
            heatingRod: defaults.string(forKey: "heatingRodHost") ?? "",
            blinds: defaults.string(forKey: "blindsHost") ?? ""
        )
    }

    @discardableResult
    public func save(_ hosts: DeviceHosts) -> Bool {
        defaults.set(hosts.inverter.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "inverterHost")
        defaults.set(hosts.heatingRod.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "heatingRodHost")
        defaults.set(hosts.blinds.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "blindsHost")
        return writePassword(hosts.password)
    }

    /// Applies the addresses of a build once, so later changes in the app stay until a build brings new ones.
    public func prefill(_ hosts: DeviceHosts) {
        let addresses = [hosts.inverter, hosts.heatingRod, hosts.blinds]
        guard hosts.isConfigured, defaults.stringArray(forKey: "prefilledHosts") != addresses, save(hosts) else { return }
        defaults.set(addresses, forKey: "prefilledHosts")
    }

    /// Found by the app itself, so it isn't part of the settings.
    public var airHost: String {
        get { defaults.string(forKey: "airHost") ?? "" }
        nonmutating set { defaults.set(newValue, forKey: "airHost") }
    }

    func rodMoved(to host: String) { defaults.set(host, forKey: "heatingRodHost") }

    func beginRodSearch(at now: Date) -> Bool {
        let last = defaults.object(forKey: "lastRodSearch") as? Date ?? .distantPast
        guard abs(now.timeIntervalSince(last)) > 600 else { return false }
        defaults.set(now, forKey: "lastRodSearch")
        return true
    }

    public var lastInverter: Reading<InverterState>? {
        defaults.data(forKey: "lastInverter").flatMap { try? JSONDecoder().decode(Reading<InverterState>.self, from: $0) }
    }

    public func remember(_ reading: Reading<InverterState>) {
        defaults.set(try? JSONEncoder().encode(reading), forKey: "lastInverter")
    }

    public func forgetReading() { defaults.removeObject(forKey: "lastInverter") }

    public var lastRod: HeatingRodState? {
        defaults.data(forKey: "lastRod").flatMap { try? JSONDecoder().decode(HeatingRodState.self, from: $0) }
    }

    public func remember(_ rod: HeatingRodState) {
        defaults.set(try? JSONEncoder().encode(rod), forKey: "lastRod")
    }

    public func forgetRod() { defaults.removeObject(forKey: "lastRod") }

    private var passwordQuery: [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "feynman.inverter",
            kSecAttrAccount: "password",
        ]
        if let keychainGroup { query[kSecAttrAccessGroup] = keychainGroup }
        return query
    }

    private func readPassword() -> String {
        var query = passwordQuery
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return ""
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func writePassword(_ password: String) -> Bool {
        SecItemDelete(passwordQuery as CFDictionary)
        // Most inverters use the empty default password, which needs no keychain entry.
        guard !password.isEmpty else { return true }
        var item = passwordQuery
        item[kSecValueData] = Data(password.utf8)
        // The widget refreshes while the phone is locked.
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
