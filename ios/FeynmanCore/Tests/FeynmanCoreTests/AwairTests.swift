import XCTest
@testable import FeynmanCore

private let answer = #"{"timestamp":"2026-01-15T10:30:00.000Z","score":92,"dew_point":8.4,"temp":21.6,"humid":45.2,"abs_humid":8.9,"co2":612,"voc":150,"pm25":4}"#

final class AwairTests: XCTestCase {
    func testReadsTheValues() async throws {
        let fake = FakeDevice(["/air-data/latest": [(200, answer)]])
        let reading = try await AwairClient(host: "awair", send: fake.send).fetch()
        XCTAssertEqual(reading, AirReading(score: 92, temperatureC: 21.6, humidityPercent: 45.2, co2ppm: 612, vocPpb: 150, fineDust: 4))
    }

    func testKnowsWhichMonitorItIs() async throws {
        let fake = FakeDevice(["/settings/config/data": [(200, #"{"device_uuid":"awair-element_1234","wifi_mac":"x","ssid":"x"}"#)]])
        let monitor = try await AwairClient(host: "awair", send: fake.send).fetchMonitor()
        XCTAssertEqual(monitor, "awair-element_1234")
    }

    func testRefusesAStrangeMonitorName() async {
        // The name becomes part of a path.
        let fake = FakeDevice(["/settings/config/data": [(200, #"{"device_uuid":"../x"}"#)]])
        await assertThrows(.unexpectedResponse) { _ = try await AwairClient(host: "x", send: fake.send).fetchMonitor() }
    }

    func testRejectsOtherDevices() async {
        let fake = FakeDevice(["/air-data/latest": [(200, #"{"status":"ok"}"#)]])
        await assertThrows(.unexpectedResponse) { _ = try await AwairClient(host: "x", send: fake.send).fetch() }
    }

    func testFindsTheMonitorInTheHomeNetwork() async {
        let found = await AwairClient.find(near: "192.0.2.10") { request in
            guard request.url!.host == "192.0.2.40" else { throw URLError(.timedOut) }
            return (Data(answer.utf8), 200)
        }
        XCTAssertEqual(found, "192.0.2.40")
    }

    func testRatings() {
        XCTAssertEqual([800, 1500, 2100].map(AirRating.co2), [.good, .fair, .poor])
        XCTAssertEqual([45, 35, 80].map(AirRating.humidity), [.good, .fair, .poor])
        XCTAssertEqual([21, 27, 10].map(AirRating.temperature), [.good, .fair, .poor])
    }

    func testRemembersTheAddress() throws {
        let name = "test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SharedStore(defaults: defaults)
        XCTAssertEqual(store.airHost, "")
        store.airHost = "192.0.2.40"
        XCTAssertEqual(store.airHost, "192.0.2.40")
    }
}
