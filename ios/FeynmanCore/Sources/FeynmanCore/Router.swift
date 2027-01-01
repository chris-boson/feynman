import Foundation

/// Mobile connection and data use as the router reports them.
public struct RouterReport: Codable, Equatable, Sendable {
    public struct Device: Codable, Equatable, Sendable, Identifiable {
        /// More than one when several devices share one connection, for example behind a repeater.
        public let names: [String]
        public let received: Double
        public let sent: Double
        /// Stays the same between readings. It is the hardware address, so it must not leave the phone.
        public let key: String
        public let id: Int

        public var total: Double { received + sent }
    }

    public var network: String?
    /// In dBm, always negative.
    public var strength: Int?
    /// In dB, always negative.
    public var quality: Int?
    public var bars: Int?
    /// In bytes, since the router began to count.
    public var used: Double?
    /// Nil when the router doesn't count by device.
    public var devices: [Device]?
    /// Why there are no devices.
    public var gap: Gap?
    public var model: String?

    public enum Gap: Codable, Equatable, Sendable { case switchedOff, empty, unanswered }

    public enum Signal: Equatable, Sendable { case excellent, good, fair, weak }

    /// The usual steps for LTE.
    public var signal: Signal? {
        guard let strength else { return nil }
        return strength >= -80 ? .excellent : strength >= -90 ? .good : strength >= -100 ? .fair : .weak
    }

    /// Most of the traffic is counted for the Deco access points instead of the devices that use their Wi-Fi.
    public var seesAccessPoints: Bool {
        let devices = devices ?? []
        let points = devices.filter { device in
            device.names.count == 1 && device.names.contains { $0.range(of: "deco", options: .caseInsensitive) != nil }
        }
        return points.map(\.total).reduce(0, +) > devices.map(\.total).reduce(0, +) / 2
    }

    /// The router can forward packets past its own counters, which shows as a large gap to the total.
    public var countsTooLittle: Bool {
        guard let used, used > 0, let devices, !devices.isEmpty else { return false }
        return devices.map(\.total).reduce(0, +) < used / 2
    }
}

public enum RouterError: Error, Equatable, LocalizedError {
    /// How many wrong attempts the router has counted.
    case wrongPassword(attempts: Int?)
    /// Wrong attempts from before, perhaps by someone else. Another one could block the login.
    case earlierAttempts(Int)
    case someoneSignedIn
    case refused(Int)
    /// The first reads on a real router have to tell where they end.
    case failed(Step, DeviceError)

    public enum Step: String, Sendable {
        case visitors = "asking who is signed in", key = "getting its key", login = "signing in", token = "opening its page", answers = "reading the values"
    }

    private static func attempts(_ count: Int) -> String { count == 1 ? "1 wrong attempt" : "\(count) wrong attempts" }

    public var errorDescription: String? {
        switch self {
        case .wrongPassword(let attempts):
            let count = attempts.map { " It has counted \(Self.attempts($0)) and blocks the login for ten minutes after a few more." } ?? ""
            return "The router didn't accept the password.\(count) Please check it in the settings."
        case .earlierAttempts(let count): 
            let advice = count > 3 ? "Another one could block it, so please sign in on the router's own page first." : "Pull down if the app should try anyway."
            return "The router has already counted \(Self.attempts(count)) to sign in. \(advice)"
        case .someoneSignedIn: return "Someone is signed in to the router. Sign out there, or try again later."
        case .refused(let code): return "The router refused the login with error \(code)."
        case .failed(let step, let reason): return "This router works differently than expected. It failed at \(step.rawValue): \(reason.localizedDescription)"
        }
    }
}

/// A question to the router. There are deliberately no kinds that change something.
struct RouterQuestion: Sendable {
    enum Kind: Int { case one = 1, list = 5 }

    let kind: Kind
    let object: String
    var place = "0,0,0,0,0,0"
    var fields: [String] = []

    static let model = [RouterQuestion(kind: .one, object: "IGD_DEV_INFO", fields: ["modelName"])]
    static let mobile = [
        RouterQuestion(kind: .one, object: "WAN_LTE_LINK_CFG", place: "2,1,0,0,0,0", fields: ["connectStatus", "networkType"]),
        RouterQuestion(kind: .one, object: "WAN_LTE_INTF_CFG", place: "2,0,0,0,0,0", fields: ["totalStatistics"]),
        RouterQuestion(kind: .one, object: "LTE_NET_STATUS", place: "2,1,0,0,0,0", fields: ["sigLevel", "rfInfoRsrp", "rfInfoRsrq"]),
    ]
    static let hosts = [RouterQuestion(kind: .list, object: "LAN_HOST_ENTRY", fields: ["IPAddress", "MACAddress", "hostName"])]
    static let traffic = [RouterQuestion(kind: .list, object: "STAT_ENTRY", fields: ["macAddress", "totalBytesRx", "totalBytesTx"])]

    // Without fields, it names all of them.
    static let counting = [RouterQuestion(kind: .one, object: "STAT_CFG")]

    static func body(_ questions: [RouterQuestion]) -> String {
        body(questions.map { ($0.kind.rawValue, $0.object, $0.place, $0.fields) })
    }

    static let logout = body([(8, "/cgi/logout", "0,0,0,0,0,0", [])])

    private static func body(_ parts: [(Int, String, String, [String])]) -> String {
        parts.map { String($0.0) }.joined(separator: "&") + "\r\n" + parts.enumerated().map { index, part in
            "[\(part.1)#\(part.2)#0,0,0,0,0,0]\(index),\(part.3.count)\r\n\(part.3.joined(separator: "\r\n"))\r\n"
        }.joined()
    }
}

/// The router's answers, by the number of the question. Each has one entry or several.
struct RouterAnswers {
    private var entries: [Int: [[String: String]]] = [:]

    init(_ text: String) {
        var current: Int?
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") {
                // "[error]0" closes the answer.
                current = line.hasPrefix("[error") ? nil : line.split(separator: "]").last.flatMap { Int($0) }
                if let current { entries[current, default: []].append([:]) }
            } else if let current, let equals = line.firstIndex(of: "="), let last = entries[current]?.indices.last {
                entries[current]?[last][String(line[..<equals])] = String(line[line.index(after: equals)...])
            }
        }
    }

    var isEmpty: Bool { entries.isEmpty }
    func list(_ index: Int = 0) -> [[String: String]] { entries[index] ?? [] }
    func one(_ index: Int = 0) -> [String: String] { list(index).first ?? [:] }
}

extension RouterReport {
    /// - Parameter known: the app's own names for devices, by address.
    init(model: RouterAnswers?, mobile: RouterAnswers?, hosts: RouterAnswers?, traffic: RouterAnswers?, counting: RouterAnswers? = nil, known: [String: String]) {
        self.model = model?.one()["modelName"].flatMap { $0.isEmpty ? nil : $0 }
        let link = mobile?.one(0) ?? [:]
        let signal = mobile?.one(2) ?? [:]
        // Zero stands for no value.
        func level(_ name: String) -> Int? { signal[name].flatMap { Int($0) }.flatMap { $0 < 0 ? $0 : nil } }
        network = link["networkType"].flatMap { Int($0) }.flatMap { Self.networks[$0] }
        strength = level("rfInfoRsrp")
        quality = level("rfInfoRsrq")
        bars = signal["sigLevel"].flatMap { Int($0) }
        used = mobile?.one(1)["totalStatistics"].flatMap { Double($0) }
        devices = Self.devices(hosts?.list() ?? [], traffic?.list() ?? [], known)
        if devices == nil {
            let isOff = counting?.one().contains { $0.key.lowercased() == "enable" && $0.value == "0" } ?? false
            gap = isOff ? .switchedOff : traffic == nil ? .unanswered : .empty
        }
    }

    private static let networks = [0: "No service", 1: "2G", 2: "3G", 3: "4G", 4: "3G", 5: "2G", 6: "3G", 7: "4G+", 8: "5G"]

    private static func devices(_ hosts: [[String: String]], _ traffic: [[String: String]], _ known: [String: String]) -> [Device]? {
        func key(_ address: String?) -> String { (address ?? "").filter(\.isHexDigit).uppercased() }
        let names = Dictionary(grouping: hosts) { key($0["MACAddress"]) }.mapValues { hosts in
            hosts.compactMap { host -> String? in
                if let name = host["IPAddress"].flatMap({ known[$0] }) { return name }
                let name = host["hostName"] ?? ""
                return ["", "unknown", "*", "--"].contains(name.lowercased()) ? nil : name
            }
        }
        let counted = traffic.compactMap { entry -> Device? in
            guard let received = entry["totalBytesRx"].flatMap({ Double($0) }), let sent = entry["totalBytesTx"].flatMap({ Double($0) }),
                  received + sent > 0
            else { return nil }
            var seen = Set<String>()
            let names = (names[key(entry["macAddress"])] ?? []).filter { seen.insert($0).inserted }.sorted()
            return Device(names: names, received: received, sent: sent, key: key(entry["macAddress"]), id: 0)
        }
        guard !counted.isEmpty else { return nil }
        return counted.sorted { $0.total > $1.total }.enumerated().map {
            Device(names: $1.names, received: $1.received, sent: $1.sent, key: $1.key, id: $0)
        }
    }
}

extension SharedStore {
    /// Stops the app from trying a wrong password again, because the router blocks the login after a few.
    public var routerRefusedPassword: Bool {
        get { text("routerRefusedPassword") == "yes" }
        nonmutating set { set(newValue ? "yes" : "", "routerRefusedPassword") }
    }

    public var lastRouter: Reading<RouterReport>? {
        get { reading("lastRouter").flatMap { try? JSONDecoder().decode(Reading<RouterReport>.self, from: $0) } }
        nonmutating set { set(newValue.flatMap { try? JSONEncoder().encode($0) }, "lastRouter") }
    }
}
