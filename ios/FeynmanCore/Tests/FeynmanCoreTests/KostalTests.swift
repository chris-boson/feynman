import XCTest
@testable import FeynmanCore

/// Answers requests by path suffix and records what was asked.
final class FakeDevice: @unchecked Sendable {
    typealias Answer = (Int, String)
    private let lock = NSLock()
    private var answers: [String: [Answer]]
    private(set) var requests: [URLRequest] = []

    init(_ answers: [String: [Answer]]) { self.answers = answers }

    var send: HTTPSend {
        { request in
            self.lock.withLock {
                self.requests.append(request)
                let path = request.url!.path
                guard var queue = self.answers[path], let next = queue.first else { return (Data(), 404) }
                // The last answer repeats.
                if queue.count > 1 { queue.removeFirst(); self.answers[path] = queue }
                return (Data(next.1.utf8), next.0)
            }
        }
    }

    func count(_ path: String) -> Int { requests.filter { $0.url!.path == path }.count }
}

private let login: [String: [FakeDevice.Answer]] = [
    "/api/v1/auth/start": [(200, #"{"nonce":"n","transactionId":"t","salt":"c2FsdA==","rounds":10}"#)],
    "/api/v1/auth/finish": [(200, #"{"token":"dG9rZW4=","signature":"x"}"#)],
    "/api/v1/auth/create_session": [(200, #"{"sessionId":"s1"}"#)],
    "/api/v1/auth/logout": [(200, "")],
]

// Real values from the inverter, taken from the web version's fixtures.
private let live = """
[{"moduleid":"devices:local","processdata":[{"id":"Grid_P","value":444},{"id":"Home_P","value":1824}]},
 {"moduleid":"devices:local:pv1","processdata":[{"id":"P","value":1425.4}]},
 {"moduleid":"devices:local:pv2","processdata":[{"id":"P","value":-0.1}]},
 {"moduleid":"devices:local:battery","processdata":[{"id":"SoC","value":5},{"id":"P","value":-1},{"id":"WorkCapacity","value":8760}]}]
"""

private func device(_ processdata: [FakeDevice.Answer]) -> FakeDevice {
    FakeDevice(login.merging(["/api/v1/processdata": processdata]) { $1 })
}

final class KostalTests: XCTestCase {
    /// Expected values were computed with the web version's Node crypto calls.
    func testHandshakeMatchesTheWebVersion() throws {
        let handshake = try KostalHandshake(
            password: "s3cret", clientNonce: "Y2xpZW50Tm9uY2U=", serverNonce: "Y2xpZW50Tm9uY2U=c2VydmVy",
            salt: "c2FsdHNhbHQ=", rounds: 29000
        )
        XCTAssertEqual(handshake.proof.base64EncodedString(), "KeWN0DvXSmXia6R+SjhEGX/VkKKPjW8oDyYxPyqgsT0=")

        let sealed = try handshake.seal(token: "dG9rZW4=", iv: Data(repeating: 7, count: 16))
        XCTAssertEqual(sealed.payload.base64EncodedString(), "NXuqw09JXqU=")
        XCTAssertEqual(sealed.tag.base64EncodedString(), "DIXNL7SdXBjMdugl/3AUag==")
    }

    func testReadsLiveValues() async throws {
        let state = try await KostalClient(host: "inverter.local", send: device([(200, live)]).send).fetchState()
        XCTAssertEqual(state.solarW!, 1425.3, accuracy: 0.01)
        XCTAssertEqual(state.houseW, 1824)
        XCTAssertEqual(state.gridW, 444)
        XCTAssertEqual(state.batteryPercent, 5)
        XCTAssertNil(state.today)
    }

    func testKeepsLiveValuesWhenTotalsFail() async throws {
        let state = try await KostalClient(host: "h", send: device([(200, live), (404, "")]).send).fetchState()
        XCTAssertEqual(state.houseW, 1824)
        XCTAssertNil(state.today)
    }

    func testLogsInAgainWhenTheSessionExpired() async throws {
        let fake = device([(200, live), (200, "[]"), (401, ""), (200, live), (200, "[]")])
        let client = KostalClient(host: "h", send: fake.send)
        _ = try await client.fetchState()
        let second = try await client.fetchState()
        XCTAssertEqual(second.houseW, 1824)
        XCTAssertEqual(fake.count("/api/v1/auth/start"), 2)
    }

    func testReusesTheSession() async throws {
        let fake = device([(200, live)])
        let client = KostalClient(host: "h", send: fake.send)
        _ = try await client.fetchState()
        _ = try await client.fetchState()
        XCTAssertEqual(fake.count("/api/v1/auth/start"), 1)
    }

    func testReportsAWrongPassword() async {
        let fake = FakeDevice(login.merging(["/api/v1/auth/finish": [(401, "")]]) { $1 })
        await assertThrows(.unauthorized) { _ = try await KostalClient(host: "h", send: fake.send).fetchState() }
    }

    func testReportsAnUnreachableInverter() async {
        await assertThrows(.unreachable) {
            _ = try await KostalClient(host: "h", send: { _ in throw URLError(.timedOut) }).fetchState()
        }
    }

    func testRejectsAHostThatIsAnAddressWithAPath() async {
        await assertThrows(.invalidHost) { _ = try await KostalClient(host: "http://a/b").fetchState() }
    }

    func testMapsTotals() throws {
        func field(_ name: String, _ value: Double) -> ProcessModule.Field { .init(id: "Statistic:\(name):Day", value: value) }
        let stats = try XCTUnwrap(KostalClient.mapStats([ProcessModule(moduleid: "scb:statistic:EnergyFlow", processdata: [
            field("Yield", 12400), field("EnergyPv1", 13000), field("EnergyPv2", 800), field("EnergyHome", 7200),
            field("EnergyHomePv", 4900), field("EnergyHomeBat", 1100), field("EnergyHomeGrid", 1200),
            field("EnergyChargePv", 4300), field("EnergyChargeGrid", 100), field("Autarky", 83),
        ])]))
        XCTAssertEqual(stats, EnergyStats(
            solarWh: 13800, houseWh: 7200, boughtWh: 1300, fedInWh: 6400,
            batteryInWh: 4400, batteryOutWh: nil, selfSufficiencyPercent: 83
        ))
    }
}

func assertThrows(_ expected: DeviceError, file: StaticString = #filePath, line: UInt = #line, _ body: () async throws -> Void) async {
    do {
        try await body()
        XCTFail("Expected \(expected)", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? DeviceError, expected, file: file, line: line)
    }
}
