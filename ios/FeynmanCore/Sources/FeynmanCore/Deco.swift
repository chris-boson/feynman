import Foundation

/// The Wi-Fi access points and who is connected to them right now.
public struct DecoReport: Equatable, Sendable {
    public struct Point: Equatable, Sendable, Identifiable {
        /// Its hardware address.
        public let id: String
        public let name: String
        public let isMain: Bool
        public let isOnline: Bool
        let address: String?
    }

    public struct Client: Equatable, Sendable, Identifiable {
        /// Its hardware address, which must not leave the phone.
        public let id: String
        public let name: String
        /// Nil when the Decos only tell about all clients together.
        public let point: Point.ID?
        public let connection: Connection?
        /// In kilobits a second.
        public let down: Double
        public let up: Double
        public let isGuest: Bool
    }

    public enum Connection: Equatable, Sendable { case wired, band2, band5, band6 }

    public var points: [Point]
    public var clients: [Client]

    public var down: Double { clients.map(\.down).reduce(0, +) }
    public var up: Double { clients.map(\.up).reduce(0, +) }

    /// Who moves the most data at the moment.
    public var busiest: Client? {
        clients.max { $0.down + $0.up < $1.down + $1.up }.flatMap { $0.down + $0.up > 0 ? $0 : nil }
    }

    public func clients(at point: Point.ID?) -> [Client] { clients.filter { $0.point == point } }
}

extension DecoReport {
    /// The Decos wrap names in base64, and not all of them do.
    static func name(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        let decoded = Data(base64Encoded: text).flatMap { String(data: $0, encoding: .utf8) }
        guard let decoded, !decoded.isEmpty, !decoded.unicodeScalars.contains(where: { $0.value < 32 }) else { return text }
        return decoded
    }

    /// Rooms from the Deco app's own list come as "living_room".
    private static func room(_ value: Any?) -> String? {
        guard let text = value as? String, let first = text.first else { return nil }
        return String(first).uppercased() + String(text.dropFirst()).replacingOccurrences(of: "_", with: " ")
    }

    static func points(_ result: [String: Any]) -> [Point]? {
        (result["device_list"] as? [[String: Any]])?.compactMap { entry in
            guard let id = entry["mac"] as? String, !id.isEmpty else { return nil }
            return Point(
                id: id, name: name(entry["custom_nickname"]) ?? room(entry["nickname"]) ?? "Deco", isMain: entry["role"] as? String == "master",
                isOnline: entry["group_status"] as? String == "connected", address: entry["device_ip"] as? String
            )
        }
    }

    /// - Parameter known: the app's own names for devices, by address.
    static func clients(_ result: [String: Any], at point: Point.ID?, known: [String: String]) -> [Client]? {
        (result["client_list"] as? [[String: Any]])?.compactMap { entry in
            guard let id = entry["mac"] as? String, !id.isEmpty, entry["online"] as? Bool != false else { return nil }
            let own = (entry["ip"] as? String).flatMap { known[$0] }
            return Client(
                id: id, name: own ?? name(entry["name"]) ?? "Unknown device", point: point, connection: connection(entry),
                down: number(entry["down_speed"]), up: number(entry["up_speed"]), isGuest: entry["interface"] as? String == "guest"
            )
        }
    }

    private static func connection(_ entry: [String: Any]) -> Connection? {
        switch entry["connection_type"] as? String {
        case "wired": .wired
        case "band2_4": .band2
        case "band5", "band5_1", "band5_2": .band5
        case "band6", "band6_1", "band6_2": .band6
        default: entry["wire_type"] as? String == "wired" ? .wired : nil
        }
    }

    /// Older ones send numbers as text.
    static func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap { Double($0) } ?? 0 }
}

public enum DecoError: Error, Equatable, LocalizedError {
    /// How many more attempts the Deco allows.
    case wrongPassword(left: Int?)
    case signedOut
    case refused
    case failed(Step, DeviceError)

    public enum Step: String, Sendable {
        case key = "getting its key", login = "signing in", points = "listing the Decos", clients = "listing the devices"
    }

    public var errorDescription: String? {
        switch self {
        case .wrongPassword(let left):
            let count = left.map { $0 == 1 ? " It allows 1 more attempt." : " It allows \($0) more attempts." } ?? ""
            return "The Deco didn't accept the password.\(count) Please check it in the settings. It has to be the owner's password, not a manager's."
        case .signedOut: return "The Deco signed the app out, probably because the owner signed in to the Deco app."
        case .refused: return "The Deco refuses the sign-in at the moment, probably because the owner is signed in somewhere else. Close the Deco app and try again."
        case .failed(let step, let reason): return "This Deco works differently than expected. It failed at \(step.rawValue): \(reason.localizedDescription)"
        }
    }
}

extension SharedStore {
    /// Empty to let the app search.
    public var decoHost: String {
        get { text("decoHost") }
        nonmutating set { set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), "decoHost") }
    }

    /// Where the app found a Deco the last time.
    public var foundDeco: String {
        get { text("foundDeco") }
        nonmutating set { set(newValue, "foundDeco") }
    }

    /// Stops the app from trying a wrong password again, because a Deco blocks the login after a few.
    public var decoRefusedPassword: Bool {
        get { text("decoRefusedPassword") == "yes" }
        nonmutating set { set(newValue ? "yes" : "", "decoRefusedPassword") }
    }
}
