import Foundation

struct ProcessModule: Codable, Equatable {
    struct Field: Codable, Equatable {
        let id: String
        let value: Double?
    }
    let moduleid: String
    let processdata: [Field]
}

/// Read-only client for the Kostal PLENTICORE's local API.
public actor KostalClient {
    private struct Query: Encodable {
        let moduleid: String
        let processdataids: [String]
    }

    private static let liveQuery = [
        Query(moduleid: "devices:local", processdataids: ["Grid_P", "Home_P"]),
        Query(moduleid: "devices:local:pv1", processdataids: ["P"]),
        Query(moduleid: "devices:local:pv2", processdataids: ["P"]),
        Query(moduleid: "devices:local:battery", processdataids: ["SoC", "P", "WorkCapacity"]),
    ]

    private static let statsQuery = [
        Query(
            moduleid: "scb:statistic:EnergyFlow",
            processdataids: [
                "Yield", "EnergyPv1", "EnergyPv2", "EnergyHome", "EnergyHomePv", "EnergyHomeBat",
                "EnergyHomeGrid", "EnergyChargePv", "EnergyChargeGrid", "EnergyDischarge", "Autarky",
            ].map { "Statistic:\($0):Day" }
        ),
    ]

    private let host: String
    private let password: String
    private let send: HTTPSend
    private var sessionId: String?

    public init(host: String, password: String = "", send: @escaping HTTPSend = HTTP.live) {
        self.host = host
        self.password = password
        self.send = send
    }

    public func fetchState() async throws -> InverterState {
        let live = try await withSession { try await self.processData(Self.liveQuery, session: $0) }
        var state = Self.mapLive(live)
        // Totals are a bonus: a missing statistics module must not hide the live values.
        if let session = sessionId, let stats = try? await processData(Self.statsQuery, session: session) {
            state.today = Self.mapStats(stats)
        }
        return state
    }

    /// The inverter's five-minute log. Keep ranges short: a week takes about 20 seconds, eight months time out.
    public func fetchLog(from first: LocalDay, to last: LocalDay) async throws -> [LogRow] {
        let data = try await withSession {
            try await self.post("logdata/download", body: ["begin": first.description, "end": last.description], session: $0, timeout: 180)
        }
        return InverterLog.parse(String(decoding: data, as: UTF8.self))
    }

    /// Frees the device's session slot; for short-lived callers such as the widget.
    public func logOut() async {
        guard let session = sessionId else { return }
        sessionId = nil
        _ = try? await post("auth/logout", body: [String: String](), session: session)
    }

    private func withSession<T>(_ call: (String) async throws -> T) async throws -> T {
        if let session = sessionId {
            do {
                return try await call(session)
            } catch DeviceError.unauthorized {
                sessionId = nil
            }
        }
        let session = try await logIn()
        sessionId = session
        return try await call(session)
    }

    private func logIn() async throws -> String {
        struct Start: Decodable { let nonce: String, transactionId: String, salt: String, rounds: Int }
        struct Finish: Decodable { let token: String }
        struct Session: Decodable { let sessionId: String }

        let clientNonce = KostalHandshake.randomBytes(12).base64EncodedString()
        let start = try HTTP.decode(Start.self, from: await post(
            "auth/start", body: ["username": KostalHandshake.username, "nonce": clientNonce]
        ))
        let handshake = try KostalHandshake(
            password: password, clientNonce: clientNonce,
            serverNonce: start.nonce, salt: start.salt, rounds: start.rounds
        )
        let finish = try HTTP.decode(Finish.self, from: await post(
            "auth/finish",
            body: ["transactionId": start.transactionId, "proof": handshake.proof.base64EncodedString()]
        ))
        let iv = KostalHandshake.randomBytes(16)
        let sealed = try handshake.seal(token: finish.token, iv: iv)
        return try HTTP.decode(Session.self, from: await post("auth/create_session", body: [
            "iv": iv.base64EncodedString(),
            "tag": sealed.tag.base64EncodedString(),
            "transactionId": start.transactionId,
            "payload": sealed.payload.base64EncodedString(),
        ])).sessionId
    }

    private func processData(_ query: [Query], session: String) async throws -> [ProcessModule] {
        try HTTP.decode([ProcessModule].self, from: await post("processdata", body: query, session: session))
    }

    private func post(_ path: String, body: some Encodable, session: String? = nil, timeout: TimeInterval = 10) async throws -> Data {
        var request = URLRequest(url: try HTTP.url(host: host, path: "/api/v1/\(path)"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let session { request.setValue("Session \(session)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(body)
        return try await HTTP.load(request, using: send)
    }

    static func mapLive(_ modules: [ProcessModule]) -> InverterState {
        func value(_ module: String, _ id: String) -> Double? {
            modules.first { $0.moduleid == module }?.processdata.first { $0.id == id }?.value
        }
        return InverterState(
            // Dc_P would also include battery discharge, so add up the panel strings.
            solarW: sum([value("devices:local:pv1", "P"), value("devices:local:pv2", "P")]),
            houseW: value("devices:local", "Home_P"),
            gridW: value("devices:local", "Grid_P"),
            batteryW: value("devices:local:battery", "P"),
            batteryPercent: value("devices:local:battery", "SoC"),
            batteryCapacityWh: value("devices:local:battery", "WorkCapacity")
        )
    }

    static func mapStats(_ modules: [ProcessModule]) -> EnergyStats? {
        guard let fields = modules.first(where: { $0.moduleid == "scb:statistic:EnergyFlow" })?.processdata,
              !fields.isEmpty else { return nil }
        func day(_ name: String) -> Double? { fields.first { $0.id == "Statistic:\(name):Day" }?.value }

        var fedIn: Double?
        if let yield = day("Yield"), let pv = day("EnergyHomePv"), let battery = day("EnergyHomeBat") {
            fedIn = yield - pv - battery
        }
        var bought: Double?
        if let home = day("EnergyHomeGrid"), let charge = day("EnergyChargeGrid") { bought = home + charge }

        return EnergyStats(
            solarWh: sum([day("EnergyPv1"), day("EnergyPv2")]),
            houseWh: day("EnergyHome"),
            boughtWh: bought,
            fedInWh: fedIn,
            batteryInWh: sum([day("EnergyChargePv"), day("EnergyChargeGrid")]),
            batteryOutWh: day("EnergyDischarge"),
            selfSufficiencyPercent: day("Autarky")
        )
    }

    private static func sum(_ values: [Double?]) -> Double? {
        let known = values.compactMap { $0 }
        return known.isEmpty ? nil : known.reduce(0, +)
    }
}
