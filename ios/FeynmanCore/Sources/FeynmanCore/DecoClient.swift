import CryptoKit
import Foundation

/// One visit to TP-Link's Deco access points. Signing in puts the owner out of the Deco app, so a visit never signs in a
/// second time by itself. It only reads.
/// The protocol was learned from https://github.com/amosyuen/ha-tplink-deco (MIT License).
public actor DecoVisit {
    private struct PublicKey {
        let modulus: String
        let exponent: String

        init?(_ parts: Any?) {
            guard let parts = parts as? [String], parts.count == 2, parts[0].count >= 128, parts[0].count % 8 == 0 else { return nil }
            modulus = parts[0]
            exponent = parts[1]
        }
    }

    private struct Access {
        let secret: SessionKey
        let signKey: PublicKey
        let sequence: Int
        let identity: String
        var token = ""

        func body(_ text: String) throws -> String {
            let data = try secret.seal(text)
            let signed = "k=\(secret.key)&i=\(secret.iv)&h=\(identity)&s=\(sequence + data.utf8.count)"
            let sign = try RawRSA.encryptPadded(signed, modulus: signKey.modulus, exponent: signKey.exponent)
            return "sign=\(sign)&data=\(data.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")"
        }
    }

    /// There are deliberately no questions that change something.
    private enum Question {
        case points, clients(of: String), signOut

        var path: String {
            switch self {
            case .points: "device?form=device_list"
            case .clients: "client?form=client_list"
            case .signOut: "system?form=logout"
            }
        }

        var text: String {
            switch self {
            case .points: #"{"operation":"read"}"#
            case .clients(let point): #"{"operation":"read","params":{"device_mac":"\#(point)"}}"#
            case .signOut: #"{"operation":"logout"}"#
            }
        }
    }

    private static let everyone = "default"

    private let host: String
    private let send: HTTPSend
    private let secret: SessionKey
    private var access: Access?
    private var points: [DecoReport.Point] = []
    private var asksEachPoint = true

    public init(host: String, send: @escaping HTTPSend = HTTP.liveAtHome) { self.init(host: host, secret: SessionKey(), send: send) }

    init(host: String, secret: SessionKey, send: @escaping HTTPSend) {
        self.host = host
        self.secret = secret
        self.send = send
    }

    /// Whether a Deco answers here. Needs no password.
    public static func isDeco(_ host: String, timeout: TimeInterval = 3, send: @escaping HTTPSend = HTTP.liveAtHome) async -> Bool {
        let answer = try? await DecoVisit(host: host, send: send).ask("login?form=keys", #"{"operation":"read"}"#, timeout: timeout)
        return PublicKey((answer?["result"] as? [String: Any])?["password"]) != nil
    }

    /// Where the main Deco is, if it is another one.
    public var mainAddress: String? { points.first { $0.isMain }?.address.flatMap { $0.isEmpty || $0 == host ? nil : $0 } }

    public var isSignedIn: Bool { access != nil }

    public func signIn(password: String) async throws {
        let read = #"{"operation":"read"}"#
        let (passwordKey, access) = try await step(.key) {
            let keys = try await ask("login?form=keys", read)["result"] as? [String: Any]
            let auth = try await ask("login?form=auth", read)["result"] as? [String: Any]
            guard let passwordKey = PublicKey(keys?["password"]), let signKey = PublicKey(auth?["key"]), let auth, auth["seq"] != nil else {
                throw DeviceError.unexpectedResponse
            }
            let identity = Insecure.MD5.hash(data: Data("admin\(password)".utf8)).map { String(format: "%02x", $0) }.joined()
            return (passwordKey, Access(secret: secret, signKey: signKey, sequence: Int(DecoReport.number(auth["seq"])), identity: identity))
        }
        let answer = try await step(.login) {
            let sealed = try RawRSA.encryptPadded(password, modulus: passwordKey.modulus, exponent: passwordKey.exponent)
            let body = try access.body(#"{"params":{"password":"\#(sealed)"},"operation":"login"}"#)
            do {
                return try Self.opened(try await ask("login?form=login", body), access.secret)
            } catch let error as DeviceError where error == .http(403) || error == .unauthorized {
                throw DecoError.refused
            }
        }
        let result = answer["result"] as? [String: Any]
        switch Self.code(answer) {
        case "0": break
        case "-5002": throw DecoError.wrongPassword(left: result?["attemptsAllowed"].map { Int(DecoReport.number($0)) })
        case let code: throw DecoError.failed(.login, .refused(Int(code) ?? 0))
        }
        guard let token = result?["stok"] as? String, !token.isEmpty else { throw DecoError.failed(.login, .unexpectedResponse) }
        self.access = access
        self.access?.token = token
    }

    /// - Parameters:
    ///   - known: the app's own names for devices, by address.
    ///   - partly: gets what is there so far, because each Deco takes its time.
    public func report(known: [String: String] = [:], partly: @Sendable (DecoReport) async -> Void = { _ in }) async throws -> DecoReport {
        points = try await step(.points) {
            guard let points = DecoReport.points(try await read(.points)) else { throw DeviceError.unexpectedResponse }
            return points
        }
        await partly(DecoReport(points: points, clients: []))
        return DecoReport(points: points, clients: try await step(.clients) { try await clients(known, partly) })
    }

    public func signOut() async {
        guard access != nil else { return }
        _ = try? await read(.signOut)
        access = nil
    }

    private func clients(_ known: [String: String], _ partly: @Sendable (DecoReport) async -> Void) async throws -> [DecoReport.Client] {
        // The main one last, because it may also name those of the others.
        let online = points.filter(\.isOnline).sorted { !$0.isMain && $1.isMain }
        if asksEachPoint {
            var found: [DecoReport.Client] = []
            var ids = Set<String>()
            var answered = false
            for point in online {
                do {
                    guard let clients = DecoReport.clients(try await read(.clients(of: point.id)), at: point.id, known: known) else { continue }
                    answered = true
                    found += clients.filter { ids.insert($0.id).inserted }
                    await partly(DecoReport(points: points, clients: found))
                } catch let error as DeviceError where error != .unreachable {
                    // One that is just restarting must not cost the others.
                    continue
                }
            }
            if answered { return found }
            asksEachPoint = false
        }
        guard let clients = DecoReport.clients(try await read(.clients(of: Self.everyone)), at: nil, known: known) else {
            throw DeviceError.unexpectedResponse
        }
        return clients
    }

    private func read(_ question: Question) async throws -> [String: Any] {
        guard let access else { throw DecoError.signedOut }
        let answer: [String: Any]
        do {
            answer = try Self.opened(try await ask(question.path, try access.body(question.text), token: access.token), access.secret)
        } catch let error as DeviceError where error == .http(403) || error == .unauthorized {
            self.access = nil
            throw DecoError.signedOut
        }
        switch Self.code(answer) {
        case "0": return answer["result"] as? [String: Any] ?? [:]
        case "-5002", "timeout", "empty":
            self.access = nil
            throw DecoError.signedOut
        case let code: throw DeviceError.refused(Int(code) ?? 0)
        }
    }

    private func step<Value>(_ step: DecoError.Step, _ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch let error as DeviceError where error != .unreachable && error != .invalidHost {
            throw DecoError.failed(step, error)
        }
    }

    private static func code(_ answer: [String: Any]) -> String {
        guard let code = answer["error_code"] ?? answer["errorcode"] else { return "0" }
        let text = (code as? NSNumber)?.stringValue ?? code as? String ?? "?"
        return text.isEmpty ? "0" : text
    }

    /// An error can come sealed or open, and an ended visit sometimes gets an empty answer.
    private static func opened(_ answer: [String: Any], _ secret: SessionKey) throws -> [String: Any] {
        guard code(answer) == "0" else { return answer }
        guard let data = answer["data"] as? String else { throw DeviceError.unexpectedResponse }
        if data.isEmpty { return ["error_code": "empty"] }
        return try object(Data(try secret.open(data).utf8))
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw DeviceError.unexpectedResponse }
        return object
    }

    private nonisolated func ask(_ path: String, _ body: String, token: String = "", timeout: TimeInterval = 10) async throws -> [String: Any] {
        let place = token.isEmpty ? "" : "admin/"
        var request = URLRequest(url: try HTTP.url(host: host, path: "/cgi-bin/luci/;stok=\(token)/\(place)\(path)", scheme: "https"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        return try Self.object(try await HTTP.load(request, using: send))
    }
}
