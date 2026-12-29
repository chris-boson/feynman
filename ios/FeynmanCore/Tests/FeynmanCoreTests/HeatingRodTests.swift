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

    func testReadsAnswersWithControlCharacters() async throws {
        let fake = FakeDevice(["/data.jsn": [(200, "{\"device\":\"AC ELWA-E\",\r\n\"ctrlstate\":\"P=\u{1}9\",\"power\":600}")]])
        let state = try await HeatingRodClient(host: "rod", send: fake.send).fetchState()
        XCTAssertEqual(state.powerW, 600)
        XCTAssertEqual(fake.count("/data.jsn"), 1)
    }

    func testRetriesACutOffAnswerOnce() async throws {
        let fake = FakeDevice(["/data.jsn": [(200, #"{"device":"AC EL"#), (200, #"{"device":"AC ELWA-E","power":0}"#)]])
        let state = try await HeatingRodClient(host: "rod", send: fake.send).fetchState()
        XCTAssertEqual(state.powerW, 0)
        XCTAssertEqual(fake.count("/data.jsn"), 2)
    }

    func testAReadingStaysCurrentForHalfAMinute() {
        let reading = Reading(state: HeatingRodState(), at: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(reading.isCurrent(at: Date(timeIntervalSince1970: 129)))
        XCTAssertFalse(reading.isCurrent(at: Date(timeIntervalSince1970: 130)))
    }

    func testRejectsOtherDevices() async {
        let fake = FakeDevice(["/data.jsn": [(200, #"{"device":"Toaster"}"#)]])
        await assertThrows(.unsupportedDevice) { _ = try await HeatingRodClient(host: "rod", send: fake.send).fetchState() }
    }
}
