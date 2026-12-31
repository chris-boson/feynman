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

    func testReadsPrices() throws {
        let json = #"{"devices":{},"prices":{"tariffs":[{"perKWh":0.5,"isEstimate":true},{"from":"2026-01-01","perKWh":0.4,"night":{"perKWh":0.1,"fromHour":0,"untilHour":6},"perMonth":10,"isEstimate":false}],"feedInPerKWh":0.05}}"#
        let night = Tariff.Night(perKWh: 0.1, fromHour: 0, untilHour: 6)
        XCTAssertEqual(
            try JSONDecoder().decode(HomeConfig.self, from: Data(json.utf8)).prices,
            EnergyPrices(tariffs: [Tariff(perKWh: 0.5, isEstimate: true), Tariff(from: LocalDay("2026-01-01"), perKWh: 0.4, night: night, perMonth: 10)], feedInPerKWh: 0.05)
        )
    }

    func testEnteredPricesStayUntilABuildBringsNewOnes() throws {
        let name = "test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SharedStore(defaults: defaults)
        let bundled = EnergyPrices(tariffs: [Tariff(perKWh: 0.5)]), entered = EnergyPrices(tariffs: [Tariff(perKWh: 0.4)], feedInPerKWh: 0.05)

        XCTAssertEqual(store.prices, EnergyPrices())
        store.prefill(bundled)
        XCTAssertEqual(store.prices, bundled)
        store.prices = entered
        store.prefill(bundled)
        XCTAssertEqual(store.prices, entered)
        store.prefill(EnergyPrices(tariffs: [Tariff(perKWh: 0.3)]))
        XCTAssertEqual(store.prices.tariffs[0].perKWh, 0.3)

        // A build without an oil price keeps the entered one, also at the next start.
        store.prices.oilPerLitre = 1.2
        let later = EnergyPrices(tariffs: [Tariff(perKWh: 0.2)])
        store.prefill(later)
        XCTAssertEqual(store.prices.oilPerLitre, 1.2)
        store.prices.tariffs[0].perKWh = 0.25
        store.prefill(later)
        XCTAssertEqual(store.prices.tariffs[0].perKWh, 0.25)
    }

    func testReadsTheViessmannClient() throws {
        XCTAssertEqual(try JSONDecoder().decode(HomeConfig.self, from: Data(#"{"devices":{},"viessmannClient":"abc"}"#.utf8)).viessmannClient, "abc")
        XCTAssertNil(try JSONDecoder().decode(HomeConfig.self, from: Data(#"{"devices":{}}"#.utf8)).viessmannClient)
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
