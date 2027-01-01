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
            password: readSecret("feynman.inverter"),
            heatingRod: defaults.string(forKey: "heatingRodHost") ?? "",
            blinds: defaults.string(forKey: "blindsHost") ?? ""
        )
    }

    @discardableResult
    public func save(_ hosts: DeviceHosts) -> Bool {
        defaults.set(hosts.inverter.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "inverterHost")
        defaults.set(hosts.heatingRod.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "heatingRodHost")
        defaults.set(hosts.blinds.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "blindsHost")
        return writeSecret(hosts.password, "feynman.inverter")
    }

    /// Applies the addresses of a build once, so later changes in the app stay until a build brings new ones.
    public func prefill(_ hosts: DeviceHosts) {
        let addresses = [hosts.inverter, hosts.heatingRod, hosts.blinds]
        guard hosts.isConfigured, defaults.stringArray(forKey: "prefilledHosts") != addresses, save(hosts) else { return }
        defaults.set(addresses, forKey: "prefilledHosts")
    }

    public var prices: EnergyPrices {
        get { readPrices("energyPrices") ?? EnergyPrices() }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "energyPrices") }
    }

    /// Like the addresses, once per change.
    public func prefill(_ prices: EnergyPrices) {
        guard readPrices("prefilledPrices") != prices else { return }
        var new = prices
        // Builds didn't always know it, but its owner may have typed it.
        new.oilPerLitre = prices.oilPerLitre ?? self.prices.oilPerLitre
        self.prices = new
        defaults.set(try? JSONEncoder().encode(prices), forKey: "prefilledPrices")
    }

    private func readPrices(_ key: String) -> EnergyPrices? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(EnergyPrices.self, from: $0) }
    }

    /// Found by the app itself, so it isn't part of the settings.
    public var airHost: String {
        get { defaults.string(forKey: "airHost") ?? "" }
        nonmutating set { defaults.set(newValue, forKey: "airHost") }
    }

    /// Which of the owner's monitors it is.
    public var airMonitor: String {
        get { defaults.string(forKey: "airMonitor") ?? "" }
        nonmutating set { defaults.set(newValue, forKey: "airMonitor") }
    }

    /// The monitor that the owner chose to look at; empty for the one in this home.
    public var airChoice: String {
        get { defaults.string(forKey: "airChoice") ?? "" }
        nonmutating set { defaults.set(newValue, forKey: "airChoice") }
    }

    /// All monitors in the owner's Awair account, as far as they are known.
    public var airMonitors: [AwairCloud.Monitor] {
        get { defaults.data(forKey: "airMonitors").flatMap { try? JSONDecoder().decode([AwairCloud.Monitor].self, from: $0) } ?? [] }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "airMonitors") }
    }

    /// Opens the past values in Awair's cloud. Only kept in the keychain.
    public var airToken: String { readSecret("feynman.awair") }

    @discardableResult
    public func saveAirToken(_ token: String) -> Bool {
        writeSecret(token.trimmingCharacters(in: .whitespacesAndNewlines), "feynman.awair")
    }

    public var routerPassword: String { readSecret("feynman.router") }

    @discardableResult
    public func saveRouterPassword(_ password: String) -> Bool {
        guard password != routerPassword else { return true }
        routerRefusedPassword = false
        return writeSecret(password, "feynman.router")
    }

    /// The password of the Decos' owner.
    public var decoPassword: String { readSecret("feynman.deco") }

    @discardableResult
    public func saveDecoPassword(_ password: String) -> Bool {
        guard password != decoPassword else { return true }
        decoRefusedPassword = false
        return writeSecret(password, "feynman.deco")
    }

    /// Porsche's long-lived token. The password isn't stored at all.
    public var carToken: String { readSecret("feynman.porsche") }

    @discardableResult
    public func saveCarToken(_ token: String) -> Bool { writeSecret(token, "feynman.porsche") }

    public var lastCar: Reading<CarState>? {
        defaults.data(forKey: "lastCar").flatMap { try? JSONDecoder().decode(Reading<CarState>.self, from: $0) }
    }

    public func remember(_ car: Reading<CarState>) { defaults.set(try? JSONEncoder().encode(car), forKey: "lastCar") }

    public func forgetCar() { defaults.removeObject(forKey: "lastCar") }

    /// Names the owner's own access in Viessmann's developer portal.
    public var boilerClientID: String {
        get { defaults.string(forKey: "boilerClient") ?? "" }
        nonmutating set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "boilerClient") }
    }

    /// Viessmann's long-lived token. The password never passes through the app's own code.
    public var boilerToken: String { readSecret("feynman.viessmann") }

    @discardableResult
    public func saveBoilerToken(_ token: String) -> Bool { writeSecret(token, "feynman.viessmann") }

    public var lastBoiler: Reading<BoilerState>? {
        get { defaults.data(forKey: "lastBoiler").flatMap { try? JSONDecoder().decode(Reading<BoilerState>.self, from: $0) } }
        nonmutating set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "lastBoiler") }
    }

    /// The key is only kept in the keychain.
    public var backup: BackupTarget { BackupTarget(address: defaults.string(forKey: "backupAddress") ?? "", key: readSecret("feynman.backup")) }

    @discardableResult
    public func save(_ backup: BackupTarget) -> Bool {
        defaults.set(backup.address, forKey: "backupAddress")
        return writeSecret(backup.key, "feynman.backup")
    }

    func rodMoved(to host: String) {
        defaults.set(host, forKey: "heatingRodHost")
        noteMove("rod")
    }

    func text(_ key: String) -> String { defaults.string(forKey: key) ?? "" }
    func dates(_ key: String) -> [String: Date] { defaults.dictionary(forKey: key) as? [String: Date] ?? [:] }
    func reading(_ key: String) -> Data? { defaults.data(forKey: key) }
    func set(_ value: Any?, _ key: String) { defaults.set(value, forKey: key) }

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

    public var lastBlinds: KnownBlinds? {
        get { defaults.data(forKey: "lastBlinds").flatMap { try? JSONDecoder().decode(KnownBlinds.self, from: $0) } }
        nonmutating set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "lastBlinds") }
    }

    /// Each is the time, the power and the water's temperature.
    func rodRows(_ writer: String) -> [[Double?]] {
        defaults.data(forKey: "rodReadings.\(writer)").flatMap { try? JSONDecoder().decode([[Double?]].self, from: $0) } ?? []
    }

    func saveRodRows(_ rows: [[Double?]], _ writer: String) {
        defaults.set(try? JSONEncoder().encode(rows), forKey: "rodReadings.\(writer)")
        defaults.set(rows.last?.first ?? nil, forKey: "lastRodRow.\(writer)")
    }

    /// On its own, because the app asks every few seconds and the list is long.
    func lastRodRow(_ writer: String) -> Double { defaults.double(forKey: "lastRodRow.\(writer)") }

    public func forgetRod() { defaults.removeObject(forKey: "lastRod") }

    private func secretQuery(_ service: String) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: "password",
        ]
        if let keychainGroup { query[kSecAttrAccessGroup] = keychainGroup }
        return query
    }

    private func readSecret(_ service: String) -> String {
        var query = secretQuery(service)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return ""
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func writeSecret(_ secret: String, _ service: String) -> Bool {
        SecItemDelete(secretQuery(service) as CFDictionary)
        // Most inverters use the empty default password, which needs no keychain entry.
        guard !secret.isEmpty else { return true }
        var item = secretQuery(service)
        item[kSecValueData] = Data(secret.utf8)
        // The widget refreshes while the phone is locked.
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
