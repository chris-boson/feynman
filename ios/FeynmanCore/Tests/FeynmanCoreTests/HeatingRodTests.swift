import XCTest
@testable import FeynmanCore

final class HeatingRodTests: XCTestCase {
    func testReadsPowerAndTemperature() async throws {
        let fake = FakeDevice(["/data.jsn": [(200, #"{"device":"AC ELWA-E","power":600,"temp1":595}"#)]])
        let state = try await HeatingRodClient(host: "rod", send: fake.send).fetchState()
        XCTAssertEqual(state, HeatingRodState(powerW: 600, waterTempC: 59.5))
    }

    func testToleratesMissingValues() async throws {
        let fake = FakeDevice(["/data.jsn": [(200, #"{"device":"AC ELWA-E","power":null,"temp1":"null"}"#)]])
        let state = try await HeatingRodClient(host: "rod", send: fake.send).fetchState()
        XCTAssertEqual(state, HeatingRodState())
    }

    func testRejectsOtherDevices() async {
        let fake = FakeDevice(["/data.jsn": [(200, #"{"device":"Toaster"}"#)]])
        await assertThrows(.unsupportedDevice) { _ = try await HeatingRodClient(host: "rod", send: fake.send).fetchState() }
    }
}
