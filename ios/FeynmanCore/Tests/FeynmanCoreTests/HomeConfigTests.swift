import XCTest
@testable import FeynmanCore

final class HomeConfigTests: XCTestCase {
    func testReadsTheWebVersionsConfig() throws {
        let json = #"{"devices":{"kostal":{"host":"192.0.2.10","password":"secret","pollIntervalMs":5000},"mypv":{"host":"192.0.2.11"},"warema":{"host":"192.0.2.12"}},"car":{"minChargeW":4100}}"#
        XCTAssertEqual(
            try JSONDecoder().decode(HomeConfig.self, from: Data(json.utf8)).hosts,
            DeviceHosts(inverter: "192.0.2.10", password: "secret", heatingRod: "192.0.2.11", blinds: "192.0.2.12")
        )
    }

    func testLeavesOutMissingDevices() throws {
        let config = try JSONDecoder().decode(HomeConfig.self, from: Data(#"{"devices":{}}"#.utf8))
        XCTAssertFalse(config.hosts.isConfigured)
    }

    func testPrefillKeepsEnteredAddressesUntilABuildBringsNewOnes() throws {
        let name = "test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SharedStore(defaults: defaults)

        store.prefill(DeviceHosts(inverter: "192.0.2.10"))
        XCTAssertEqual(store.hosts.inverter, "192.0.2.10")
        store.save(DeviceHosts(inverter: "192.0.2.50"))
        store.prefill(DeviceHosts(inverter: "192.0.2.10"))
        XCTAssertEqual(store.hosts.inverter, "192.0.2.50")
        store.prefill(DeviceHosts(inverter: "192.0.2.99"))
        XCTAssertEqual(store.hosts.inverter, "192.0.2.99")
    }
}
