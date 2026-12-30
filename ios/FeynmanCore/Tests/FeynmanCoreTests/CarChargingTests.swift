import XCTest
@testable import FeynmanCore

final class CarChargingTests: XCTestCase {
    /// Rows every five minutes, all from the grid unless some power is fed in.
    private func watts(_ house: [Double], fedIn: Double = 0) -> [Double] {
        let rows = house.enumerated().map { index, watts in
            LogRow(
                time: Date(timeIntervalSince1970: 1_780_000_000 + Double(index) * 300),
                houseFromSolarW: fedIn > 0 ? watts : 0, houseFromGridW: fedIn > 0 ? 0 : watts,
                inverterW: fedIn > 0 ? watts + fedIn : 0, houseW: watts
            )
        }
        return CarCharging.watts(rows, InverterLog.durations(rows))
    }

    func testFindsALongSteadyLoadWithoutTheRestOfTheHouse() {
        XCTAssertEqual(watts([400, 4250, 4250, 4300, 4250, 400]), [0, 4000, 4000, 4050, 4000, 0])
    }

    func testLeavesOutShortAndUnsteadyLoads() {
        XCTAssertEqual(watts([400, 8000, 8000, 8000, 400]).max(), 0)
        XCTAssertEqual(watts([4000, 6000, 4100, 7000, 4500, 6500, 4000]).max(), 0)
    }

    func testLeavesOutTheHeatingRodWithTheOven() {
        XCTAssertEqual(watts([4500, 4500, 4500, 4500, 4500], fedIn: 300).max(), 0)
        XCTAssertEqual(watts([4500, 4500, 4500, 4500, 4500], fedIn: 50).max(), 4250)
        XCTAssertEqual(watts([7000, 7000, 7000, 7000, 7000], fedIn: 300).max(), 6750)
    }

    func testBridgesShortBreaks() {
        XCTAssertEqual(watts([8000, 8000, 8000, 300, 300, 8000, 8000, 8000]), [7750, 7750, 7750, 0, 0, 7750, 7750, 7750])
        XCTAssertEqual(watts([8000, 8000, 300, 300, 300, 8000, 8000]).max(), 0)
    }

    func testSplitsTheCarOverItsSources() {
        let start = 1_780_000_000 - 1_780_000_000 % 3600
        let rows = (1...12).map {
            LogRow(time: Date(timeIntervalSince1970: Double(start + $0 * 300)), houseFromBatteryW: 2000, houseFromSolarW: 4000, houseFromGridW: 2000, inverterW: 6000, houseW: 8000)
        }
        let sum = FlowSum.bins(rows, seconds: 3600)[start / 3600]!
        XCTAssertEqual(sum.car, 7750, accuracy: 1)
        XCTAssertEqual(sum.carFromSolar, 3875, accuracy: 1)
        XCTAssertEqual(sum.carFromBattery, 1937.5, accuracy: 1)
        XCTAssertEqual(sum.stacked, 8000, accuracy: 1)
    }
}
