import XCTest
@testable import FeynmanCore

private let path = "/commonCommand"
private let config = """
{"command":"getConfiguration","protocolVersion":"1.0.0","destinations":[
 {"id":7,"animationType":0,"names":["Front","","",""],"actions":[
  {"id":0,"actionType":0,"actionDescription":2,"minValue":0,"maxValue":100},
  {"id":2,"actionType":6,"actionDescription":12},
  {"id":6,"actionType":2,"actionDescription":3,"minValue":-127,"maxValue":127}]},
 {"id":9,"animationType":6,"names":["Lamp"],"actions":[{"id":0,"actionType":0,"actionDescription":8,"minValue":0,"maxValue":100}]}],
 "rooms":[{"id":1,"name":"Garden room","destinations":[7,9],"scenes":[]}],"scenes":[]}
"""
private let status = """
{"command":"getStatus","details":[{"destinationId":7,"data":{"drivingCause":0,"heartbeatError":false,"blocking":false,
 "productData":[{"actionId":0,"value":{"percentage":60}},{"actionId":6,"value":{"rotation":-30}}]}}]}
"""
private let busy = #"{"command":"getStatus","errors":[327685]}"#
private let refused = #"{"protocolVersion":"1.0.0","command":"getStatus","errors":[327684]}"#
private let front = Blind(
    id: 7, name: "Front", room: "Garden room", slats: .init(actionId: 6, minAngle: -75, maxAngle: 75), driveActionId: 0, stopActionId: 2
)

private func hub(_ answers: String...) -> (FakeDevice, WaremaClient) {
    let fake = FakeDevice([path: answers.map { (200, $0) }])
    return (fake, WaremaClient(host: "hub", send: fake.send, retryDelay: .zero))
}

private func body(_ request: URLRequest?) throws -> NSDictionary {
    try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request?.httpBody)) as? NSDictionary)
}

final class WaremaTests: XCTestCase {
    func testListsOnlySlattedBlinds() async throws {
        let (fake, client) = hub(config)
        let blinds = try await client.blinds()
        XCTAssertEqual(blinds, [front])
        XCTAssertEqual(try body(fake.requests.first), ["protocolVersion": "1.0", "command": "getConfiguration", "source": 2])
    }

    func testReadsThePosition() async throws {
        let state = try await hub(status).1.state(of: front)
        XCTAssertEqual(state, BlindState(height: 60, slatAngle: -30))
        XCTAssertEqual(state.summary(for: front), "60 % down, slats at -30°")
    }

    func testAsksAgainWhenTheHubRefusesARead() async throws {
        let (fake, client) = hub(busy, refused, status)
        let state = try await client.state(of: front)
        XCTAssertEqual(state.height, 60)
        XCTAssertEqual(fake.count(path), 3)
    }

    func testGivesUpWhenTheHubStaysBusy() async {
        let (fake, client) = hub(busy)
        await assertThrows(.refused(0x50005)) { _ = try await client.state(of: front) }
        XCTAssertEqual(fake.count(path), 4)
    }

    func testMovesHeightAndSlatsTogether() async throws {
        let (fake, client) = hub(#"{"status":0}"#)
        try await client.move(front, to: front.target(for: .closed))
        XCTAssertEqual(try body(fake.requests.first), [
            "protocolVersion": "1.0", "command": "action", "source": 2, "responseType": 1,
            "actions": [
                ["destinationId": 7, "actionId": 0, "parameters": ["percentage": 100]],
                ["destinationId": 7, "actionId": 6, "parameters": ["rotation": 75]],
            ],
        ])
    }

    func testKeepsMovesInsideTheHubsLimits() async throws {
        let (fake, client) = hub(#"{"status":0}"#)
        try await client.move(front, to: BlindTarget(slatAngle: 500))
        let actions = try XCTUnwrap(body(fake.requests.first)["actions"] as? NSArray)
        XCTAssertEqual(actions, [["destinationId": 7, "actionId": 6, "parameters": ["rotation": 75]]])
    }

    func testDoesNotRepeatAMoveWhoseAnswerWasLost() async {
        let (fake, client) = hub("cut off")
        await assertThrows(.unexpectedResponse) { try await client.move(front, to: BlindTarget(height: 0)) }
        XCTAssertEqual(fake.count(path), 1)
    }

    func testRepeatsAMoveOnlyWhenTheHubWasBusy() async throws {
        let (fake, client) = hub(busy, refused)
        await assertThrows(.refused(0x50004)) { try await client.move(front, to: BlindTarget(height: 0)) }
        XCTAssertEqual(fake.count(path), 2)
    }

    func testAMoveThatTheHubReportsAsFailedIsAnError() async {
        let (_, client) = hub(#"{"command":"action","status":3}"#)
        await assertThrows(.refused(3)) { try await client.move(front, to: BlindTarget(height: 0)) }
    }

    func testKeepsTheHubsAnswers() async throws {
        let (_, client) = hub(busy, #"{"status":0}"#)
        try await client.move(front, to: BlindTarget(height: 0))
        let log = await client.log
        XCTAssertEqual(log.count, 2)
        XCTAssertTrue(log[0].contains("327685"))
        XCTAssertTrue(log[1].contains(#""percentage":0"#))
    }

    func testLogsHowLongAnswersTakeButNotTheConfiguration() async throws {
        let (_, client) = hub(config, status)
        _ = try await client.blinds()
        _ = try await client.state(of: front)
        let log = await client.log
        XCTAssertEqual(log.count, 2)
        XCTAssertTrue(log[0].contains("0.0 s: \(config.utf8.count) bytes"))
        XCTAssertFalse(log[0].contains("Front"))
        XCTAssertTrue(log[1].contains("0.0 s: {"))
    }

    func testReadsOnlyOnceDuringAMove() async {
        let (fake, client) = hub(busy)
        await assertThrows(.refused(0x50005)) { _ = try await client.state(of: front, attempts: 1) }
        XCTAssertEqual(fake.count(path), 1)
    }

    func testStops() async throws {
        let (fake, client) = hub(#"{"status":0}"#)
        try await client.stop(front)
        XCTAssertEqual(try body(fake.requests.first)["actions"] as? NSArray, [["destinationId": 7, "actionId": 2, "parameters": [:] as NSDictionary]])
    }

    func testPresets() {
        XCTAssertEqual(front.target(for: .up), BlindTarget(height: 0, slatAngle: -75))
        XCTAssertEqual(front.target(for: .shade), BlindTarget(height: 100, slatAngle: 0))
    }

    func testReachedToleratesTheMotor() {
        let shade = front.target(for: .shade)
        XCTAssertTrue(shade.isReached(by: BlindState(height: 99, slatAngle: 5)))
        XCTAssertFalse(shade.isReached(by: BlindState(height: 99, slatAngle: 75)))
        XCTAssertFalse(shade.isReached(by: BlindState()))
        XCTAssertTrue(front.target(for: .up).isReached(by: BlindState(height: 0, slatAngle: 0)))
    }

    func testDraftMovesSeveralBlindsToTheSameSetting() {
        let mixed = [BlindState(height: 0, slatAngle: -75), BlindState(height: 100, slatAngle: 75), BlindState(height: 60, slatAngle: 0)]
        XCTAssertNil(BlindDraft().target(for: front, among: mixed))
        XCTAssertNil(BlindDraft().shownHeight(mixed))
        XCTAssertEqual(BlindDraft(height: 70, slatAngle: 30).target(for: front, among: mixed), BlindTarget(height: 70, slatAngle: 30))
    }

    func testDraftKeepsWhatWasNotTouched() {
        let mixed = [BlindState(height: 40, slatAngle: 0), BlindState(height: 100, slatAngle: 75)]
        XCTAssertEqual(BlindDraft(slatAngle: 30).target(for: front, among: mixed), BlindTarget(slatAngle: 30))
        XCTAssertEqual(BlindDraft(height: 50).target(for: front, among: mixed), BlindTarget(height: 50))
        XCTAssertEqual(BlindDraft(height: 50).target(for: front, among: [BlindState(height: 40, slatAngle: 31)]), BlindTarget(height: 50, slatAngle: 31))
    }

    func testDraftIgnoresTheSlatsOfRaisedBlinds() {
        let raised = [BlindState(height: 0, slatAngle: -75)]
        XCTAssertNil(BlindDraft().shownAngle(raised))
        XCTAssertEqual(BlindDraft(height: 50).target(for: front, among: raised), BlindTarget(height: 50))
        XCTAssertEqual(BlindDraft(height: 0, slatAngle: 30).target(for: front, among: raised), front.target(for: .up))
    }

    func testDraftForAnUnknownPosition() {
        XCTAssertNil(BlindDraft().shownHeight([]))
        XCTAssertEqual(BlindDraft(slatAngle: 30).target(for: front, among: []), BlindTarget(slatAngle: 30))
    }

    /// Runs on the build machine, which starts ios/ci/simulated-devices.mjs first.
    func testMovesASimulatedBlind() async throws {
        guard let host = ProcessInfo.processInfo.environment["FEYNMAN_SIMULATED_HUB"] else { throw XCTSkip("No simulated hub") }
        let client = WaremaClient(host: host)
        let blinds = try await client.blinds()
        let blind = try XCTUnwrap(blinds.first)
        let target = BlindTarget(height: 20, slatAngle: 30)
        try await client.move(blind, to: target)
        for _ in 1...20 {
            if target.isReached(by: try await client.state(of: blind)) { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTFail("The simulated blind didn't arrive")
    }
}
