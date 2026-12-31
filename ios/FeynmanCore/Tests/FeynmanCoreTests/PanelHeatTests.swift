import XCTest
@testable import FeynmanCore

private func day(_ text: String) -> LocalDay { LocalDay(text)! }

final class PanelHeatTests: XCTestCase {
    private func solar(_ wattHours: Double) -> EnergyAmounts {
        var amounts = EnergyAmounts()
        amounts.solar = wattHours
        amounts.houseFromSolar = wattHours
        return amounts
    }

    /// One day of the inverter's own log.
    private func log(_ day: LocalDay, solar wattHours: Double) -> HourlySeries {
        let rows = (1...12).map { LogRow(time: Date(timeIntervalSince1970: day.start + 12 * 3600 + Double($0) * 300), solarW: wattHours, houseFromSolarW: wattHours, inverterW: wattHours, houseW: wattHours) }
        var series = HourlySeries()
        series.merge(FlowSum.bins(rows, seconds: 3600))
        return series
    }

    func testFollowsTheSolarPowerOfEachDay() throws {
        let date = day("2026-06-02")
        let heat = try XCTUnwrap(PanelHeat(FlowHistory(hours: log(date, solar: 38_000))).estimate(from: date.start, to: date.adding(1).start))
        XCTAssertEqual(heat.low, 8750, accuracy: 5)
        XCTAssertEqual(heat.middle, 17_500, accuracy: 5)
        XCTAssertEqual(heat.high, 24_500, accuracy: 5)
    }

    func testDailyTotalsLackTheInvertersLosses() throws {
        let date = day("2025-05-15")
        let flows = FlowHistory(hours: log(date.adding(1), solar: 0), totals: [date: solar(9760)])
        XCTAssertEqual(try XCTUnwrap(PanelHeat(flows).estimate(from: date.start, to: date.adding(1).start)).middle, 3500, accuracy: 1)
    }

    func testDarkDaysAddNothingAndMissingOnesAreUnknown() throws {
        let first = day("2025-01-01")
        let heat = PanelHeat(FlowHistory(totals: [first: solar(1000), first.adding(2): solar(4880)]))
        XCTAssertEqual(try XCTUnwrap(heat.estimate(from: first.start, to: first.adding(1).start)).middle, 0)
        XCTAssertNil(heat.estimate(from: first.adding(1).start, to: first.adding(2).start))
        XCTAssertNil(heat.estimate(from: first.adding(-9).start, to: first.start))
        XCTAssertNil(PanelHeat().estimate(from: 0, to: 1))
        // The threshold counts for each day, not for the whole stretch.
        XCTAssertGreaterThan(try XCTUnwrap(heat.estimate(from: first.start, to: first.adding(3).start)).middle, 900)
    }
}
