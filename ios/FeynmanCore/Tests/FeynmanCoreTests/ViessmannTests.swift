import XCTest
@testable import FeynmanCore

/// Answers from a list, and remembers what was asked.
private actor FakeViessmann {
    private(set) var requests: [URLRequest] = []
    private var answers: [(Int, String)?]

    init(_ answers: [(Int, String)?]) { self.answers = answers }

    func answer(_ request: URLRequest) throws -> (Data, Int) {
        requests.append(request)
        guard !answers.isEmpty, let next = answers.removeFirst() else { throw URLError(.timedOut) }
        return (Data(next.1.utf8), next.0)
    }

    var posts: [String] { requests.filter { $0.httpMethod == "POST" && $0.url!.host!.hasPrefix("api.") }.map { "\($0.url!.path) \(String(decoding: $0.httpBody!, as: UTF8.self))" } }
    var count: Int { requests.count }
    func body(_ index: Int) -> String { String(decoding: requests[index].httpBody ?? Data(), as: UTF8.self) }
    nonisolated var send: HTTPSend { { try await self.answer($0) } }
}

private final class Kept: @unchecked Sendable { var tokens: [String] = [] }

private let token: (Int, String) = (200, #"{"access_token":"access-1","expires_in":3600}"#)
private let homes: (Int, String) = (200, #"{"data":[{"id":12,"gateways":[{"serial":"34"}]}]}"#)
private let command = "https://api.viessmann-climatesolutions.com/iot/v2/features/installations/12/gateways/34/devices/0/features/heating.circuits.0.operating.modes.active/commands/setMode"

private func features(_ mode: String, uri: String = command, executable: Bool = true) -> (Int, String) {
    (200, """
    {"data":[{"feature":"heating.burners.0.statistics","properties":{"hours":{"value":1234.5},"starts":{"value":678}}},
    {"feature":"heating.boiler.sensors.temperature.main","properties":{"value":{"type":"number","value":61.5}}},
    {"feature":"heating.circuits.0.operating.modes.active","properties":{"value":{"type":"string","value":"\(mode)"}},
     "commands":{"setMode":{"uri":"\(uri)","isExecutable":\(executable),"params":{"mode":{"constraints":{"enum":["forcedNormal","forcedReduced","heating","standby"]}}}}}}]}
    """)
}

final class ViessmannTests: XCTestCase {
    private func client(_ fake: FakeViessmann, _ kept: Kept = Kept()) -> ViessmannClient {
        ViessmannClient(clientID: "client", refreshToken: "old", send: fake.send, sleep: { _ in }) { kept.tokens.append($0) }
    }

    private func assertSwitchFails(_ answers: [(Int, String)?], _ expected: ViessmannError, posts: Int, file: StaticString = #filePath, line: UInt = #line) async {
        let fake = FakeViessmann(answers)
        do {
            _ = try await client(fake).setMode(.standby)
            XCTFail("Should fail", file: file, line: line)
        } catch { XCTAssertEqual(error as? ViessmannError, expected, file: file, line: line) }
        let sent = await fake.posts
        XCTAssertEqual(sent.count, posts, file: file, line: line)
    }

    func testReadsTheBoiler() async throws {
        let fake = FakeViessmann([token, homes, features("heating"), features("forcedReduced")])
        let client = client(fake)
        let state = try await client.boiler()
        XCTAssertEqual(state.mode, .normal)
        XCTAssertEqual(state.temperatureC, 61.5)
        XCTAssertEqual(state.burnerHours, 1234.5)
        XCTAssertEqual(state.burnerStarts, 678)
        XCTAssertEqual(state.choices, [.normal, .standby])
        let other = try await client.boiler()
        XCTAssertNil(other.mode)
        XCTAssertEqual(other.modeName, "forcedReduced")
        let paths = await fake.requests.map { $0.url!.path }
        XCTAssertEqual(paths.last, "/iot/v2/features/installations/12/gateways/34/devices/0/features")
        let posts = await fake.posts
        XCTAssertEqual(posts, [])
    }

    func testSwitchesOnceAndWaitsForTheBoiler() async throws {
        let fake = FakeViessmann([token, homes, features("heating"), (200, "{}"), features("heating"), nil, features("standby")])
        let state = try await client(fake).setMode(.standby)
        XCTAssertEqual(state.mode, .standby)
        let posts = await fake.posts
        XCTAssertEqual(posts, [#"/iot/v2/features/installations/12/gateways/34/devices/0/features/heating.circuits.0.operating.modes.active/commands/setMode {"mode":"standby"}"#])
    }

    func testSendsTheTokenOnlyToViessmann() async throws {
        let fake = FakeViessmann([token, homes, features("heating", uri: "https://example.invalid/setMode"), (200, "{}"), features("standby")])
        _ = try await client(fake).setMode(.standby)
        let hosts = await Set(fake.requests.map { $0.url!.host! })
        XCTAssertEqual(hosts, ["iam.viessmann-climatesolutions.com", "api.viessmann-climatesolutions.com"])
    }

    func testSendsNothingWhenItIsAlreadyThere() async throws {
        let fake = FakeViessmann([token, homes, features("standby")])
        let state = try await client(fake).setMode(.standby)
        XCTAssertEqual(state.mode, .standby)
        let posts = await fake.posts
        XCTAssertEqual(posts, [])
    }

    func testSwitchFailures() async {
        await assertSwitchFails([token, homes, features("heating", executable: false)], .cannotSwitch, posts: 0)
        await assertSwitchFails([token, homes, features("heating"), (400, "{}")], .refused, posts: 1)
        // It may have arrived, so it isn't sent again.
        await assertSwitchFails([token, homes, features("heating"), nil], .unconfirmed, posts: 1)
        await assertSwitchFails([token, homes, features("heating"), (200, "{}")] + Array(repeating: features("heating"), count: 18), .unconfirmed, posts: 1)
        await assertSwitchFails([token, homes, (400, #"{"errorType":"DEVICE_COMMUNICATION_ERROR"}"#)], .boilerOffline, posts: 0)
    }

    func testRenewsTheAccess() async throws {
        let kept = Kept()
        let renewed: (Int, String) = (200, #"{"access_token":"access-2","refresh_token":"new","expires_in":3600}"#)
        let fake = FakeViessmann([token, homes, (401, #"{"error":"EXPIRED TOKEN"}"#), renewed, features("heating")])
        _ = try await client(fake, kept).boiler()
        XCTAssertEqual(kept.tokens, ["new"])
        let form = await fake.body(0), last = await fake.requests.last
        XCTAssertEqual(form, "client_id=client&grant_type=refresh_token&refresh_token=old")
        XCTAssertEqual(last?.value(forHTTPHeaderField: "Authorization"), "Bearer access-2")

        do {
            _ = try await client(FakeViessmann([(400, "{}")])).boiler()
            XCTFail("Should fail")
        } catch { XCTAssertEqual(error as? ViessmannError, .signedOut) }
    }

    func testSignsInOnViessmannsPage() async throws {
        let signIn = ViessmannSignIn(clientID: " client ")
        XCTAssertEqual(signIn.page.host, "iam.viessmann-climatesolutions.com")
        XCTAssertEqual(OAuth.value("client_id", in: signIn.page), "client")
        XCTAssertEqual(OAuth.value("redirect_uri", in: signIn.page), "http://localhost:4200/")
        XCTAssertFalse(ViessmannSignIn.isCallback(signIn.page))
        let state = try XCTUnwrap(OAuth.value("state", in: signIn.page))
        let callback = try XCTUnwrap(URL(string: "http://localhost:4200/?code=the-code&state=\(state)"))
        XCTAssertTrue(ViessmannSignIn.isCallback(callback))

        let fake = FakeViessmann([(200, #"{"access_token":"a","refresh_token":"r","expires_in":3600}"#)])
        let token = try await signIn.finish(callback, send: fake.send)
        XCTAssertEqual(token.refresh, "r")
        let form = await fake.body(0)
        XCTAssertTrue(form.contains("code=the-code"))
        XCTAssertTrue(form.contains("code_verifier="))
    }

    func testRefusesAnAnswerToAnotherSignIn() async throws {
        let fake = FakeViessmann([])
        for address in ["http://localhost:4200/?code=c&state=other", "http://localhost:4200/?error=access_denied"] {
            do {
                _ = try await ViessmannSignIn(clientID: "client").finish(URL(string: address)!, send: fake.send)
                XCTFail("Should fail")
            } catch { XCTAssertEqual(error as? ViessmannError, .signInFailed) }
        }
        let count = await fake.count
        XCTAssertEqual(count, 0)
    }
}
