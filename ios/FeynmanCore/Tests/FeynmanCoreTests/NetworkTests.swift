import Network
import XCTest
@testable import FeynmanCore

final class NetworkDiagnosisTests: XCTestCase {
    private func diagnosis(_ devices: [Bool?], router: Bool?, internet: Bool?) -> NetworkDiagnosis {
        NetworkDiagnosis(devices: zip(["Inverter", "Blinds"], devices).map { ($0, $1) }, router: router, internet: internet)
    }

    func testSaysWhereTheProblemIs() {
        XCTAssertEqual(diagnosis([true, true], router: true, internet: true), .fine)
        XCTAssertEqual(diagnosis([true, false], router: true, internet: true), .devices(["Blinds"]))
        XCTAssertEqual(diagnosis([true, false], router: true, internet: false), .internet)
        XCTAssertEqual(diagnosis([true, true], router: false, internet: false), .router)
    }

    func testAnotherNetworkIsNotHome() {
        XCTAssertEqual(diagnosis([false, false], router: false, internet: nil), .notHome)
        XCTAssertEqual(diagnosis([false, false], router: true, internet: true), .notHome)
    }

    func testAWrongRouterAddressIsNoProblem() {
        XCTAssertEqual(diagnosis([true, true], router: false, internet: true), .routerAddress)
    }

    func testWaitsUntilItIsClear() {
        XCTAssertEqual(diagnosis([nil, false], router: true, internet: nil), .checking)
        XCTAssertEqual(diagnosis([true, nil], router: true, internet: true), .checking)
        XCTAssertEqual(diagnosis([nil, true], router: true, internet: false), .internet)
    }

    func testWithoutDevicesTheRouterShowsThatItIsHome() {
        XCTAssertEqual(diagnosis([], router: true, internet: true), .fine)
        XCTAssertEqual(diagnosis([], router: false, internet: true), .notHome)
    }

    func testOnlyThreeMissesInARowCount() {
        var samples = ProbeSamples()
        XCTAssertNil(samples.isAnswering)
        for time in [0.01, 0.05, 0.02] { samples.add(time) }
        XCTAssertEqual(samples.median, 0.02)
        samples.add(nil)
        samples.add(nil)
        XCTAssertEqual(samples.isAnswering, true)
        samples.add(nil)
        XCTAssertEqual(samples.isAnswering, false)
    }

    func testTheRouterIsUsuallyTheFirstAddress() {
        XCTAssertEqual(HomeNetworkSearch.router(near: "192.0.2.10"), "192.0.2.1")
        XCTAssertNil(HomeNetworkSearch.router(near: "inverter.local"))
    }

    func testRemembersAnswersAndMoves() {
        let name = UUID().uuidString, store = SharedStore(defaults: UserDefaults(suiteName: name)!)
        defer { UserDefaults().removePersistentDomain(forName: name) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.lastAnswers = ["inverter": now]
        store.noteMove("rod", at: now)
        XCTAssertEqual(store.lastAnswers, ["inverter": now])
        XCTAssertEqual(store.moves, ["rod": now])
        XCTAssertEqual(store.routerHost, "")
    }
}

/// Only with this computer itself.
final class ProbeTests: XCTestCase {
    func testReadsAddresses() {
        XCTAssertEqual(Probe.Target("192.0.2.1"), Probe.Target("192.0.2.1:80"))
        XCTAssertNil(Probe.Target(""))
        XCTAssertNil(Probe.Target("192.0.2.1:x"))
    }

    func testMeasuresAnAnswerAndNoticesARefusal() async throws {
        let listener = try NWListener(using: .tcp, on: .any), isReady = expectation(description: "ready")
        listener.newConnectionHandler = { $0.cancel() }
        listener.stateUpdateHandler = { if case .ready = $0 { isReady.fulfill() } }
        listener.start(queue: .global())
        await fulfillment(of: [isReady], timeout: 5)
        let target = try XCTUnwrap(Probe.Target("127.0.0.1", port: XCTUnwrap(listener.port).rawValue))
        let time = await Probe.time(target)
        XCTAssertLessThan(try XCTUnwrap(time), 2)

        let isClosed = expectation(description: "closed")
        listener.stateUpdateHandler = { if case .cancelled = $0 { isClosed.fulfill() } }
        listener.cancel()
        await fulfillment(of: [isClosed], timeout: 5)
        let refused = await Probe.time(target), counted = await Probe.time(target, countsRefusal: true)
        XCTAssertNil(refused)
        XCTAssertNotNil(counted)
    }
}
