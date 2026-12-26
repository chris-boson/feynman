import XCTest
@testable import FeynmanCore

final class EnergyTests: XCTestCase {
    private let sunny = InverterState(solarW: 6800, houseW: 2900, gridW: -2300, batteryW: -1400, batteryPercent: 64, batteryCapacityWh: 8760)

    func testSunnyMidday() {
        let now = EnergyNow(inverter: sunny, rodW: 2500)
        XCTAssertEqual(now.grid, .exporting)
        XCTAssertEqual(now.battery, .charging)
        XCTAssertEqual(now.sentence, "Exporting 2.3 kW, battery charging 1.4 kW, heating rod 2.5 kW")
        XCTAssertEqual(now.spareSolarW, 6200)
        XCTAssertTrue(now.enoughForCar)
        XCTAssertEqual(now.batteryKWhLeft!, 5.6, accuracy: 0.01)
    }

    func testCarChargingAtNight() {
        let now = EnergyNow(inverter: InverterState(solarW: 0, houseW: 8650, gridW: 8650, batteryW: 0), rodW: 0)
        XCTAssertEqual(now.car, CarEstimate(charging: true, watts: 8400))
        XCTAssertEqual(now.sentence, "Buying 8.7 kW from the grid, car charging")
        XCTAssertEqual(now.spareSolarW, 0)
    }

    func testSmallGridPowerIsIdle() {
        let now = EnergyNow(inverter: InverterState(solarW: 425, houseW: 653, gridW: 0, batteryW: 271), rodW: nil)
        XCTAssertEqual(now.sentence, "Solar and battery cover the house")
    }

    func testNoValues() {
        XCTAssertEqual(EnergyNow(inverter: InverterState(), rodW: nil).sentence, "No live values")
    }

    func testFormats() {
        XCTAssertEqual(Format.power(-1330), "1.3 kW")
        XCTAssertEqual(Format.power(640.4), "640 W")
        XCTAssertEqual(Format.power(nil), "–")
        XCTAssertEqual(Format.percent(77.6), "78 %")
        XCTAssertEqual(Format.temperature(59.5), "60 °C")
        XCTAssertEqual(Format.temperature(nil), "–")
    }

    func testStoreRemembersTheLastReading() throws {
        let name = "test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SharedStore(defaults: defaults)
        let reading = Reading(state: sunny, at: Date(timeIntervalSince1970: 1000))
        store.remember(reading)
        XCTAssertEqual(store.lastInverter, reading)
        store.forgetReading()
        XCTAssertNil(store.lastInverter)

        let rod = HeatingRodState(powerW: 600, waterTempC: 59.5)
        store.remember(rod)
        XCTAssertEqual(store.lastRod, rod)
        store.forgetRod()
        XCTAssertNil(store.lastRod)
    }

    func testLargeEnergiesAreRounded() {
        XCTAssertEqual(Format.energy(12_340), "12.3 kWh")
        XCTAssertEqual(Format.energy(0), "0.0 kWh")
        XCTAssertEqual(Format.energy(99_960), "100 kWh")
        XCTAssertEqual(Format.energy(1_974_700), "1,975 kWh")
    }
}
