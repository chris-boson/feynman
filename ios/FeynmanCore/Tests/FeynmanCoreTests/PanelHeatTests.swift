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
        XCTAssertEqual(heat.middle, 14_000, accuracy: 5)
        XCTAssertEqual(heat.high, 19_250, accuracy: 5)
    }

    /// A day with that much of the rod, and water readings for so many quarter hours.
    private func rod(_ day: LocalDay, _ wattHours: Double, readings: Int = 96, every: Int = 1) -> RodHistory {
        let first = Int(day.start / 900)
        var series = RodSeries()
        series.merge(Dictionary(uniqueKeysWithValues: stride(from: 0, to: readings, by: every).map { (first + $0, RodSample(wattHours: $0 == 48 ? wattHours : 0, waterC: 50)) }))
        return RodHistory(series)
    }

    private func estimate(_ day: LocalDay, _ rod: RodHistory) throws -> PanelHeat.Estimate {
        try XCTUnwrap(PanelHeat(FlowHistory(hours: log(day, solar: 38_000), rod: rod), rod: rod).estimate(from: day.start, to: day.adding(1).start))
    }

    func testTheRodLeavesLessForThePanels() throws {
        let date = day("2026-06-02")
        let heat = try estimate(date, rod(date, 14_000))
        XCTAssertEqual(heat.low, 4375, accuracy: 5)
        XCTAssertEqual(heat.middle, 9450, accuracy: 5)
        XCTAssertEqual(heat.high, 15_400, accuracy: 5)
        XCTAssertEqual(try estimate(date, rod(date, 8000)).middle, 14_000, accuracy: 5)
        XCTAssertEqual(try estimate(date, rod(date, 30_000)).middle, 4900, accuracy: 5)
        XCTAssertEqual(try estimate(date, rod(date, 14_000, every: 2)).middle, 9450, accuracy: 5)
    }

    func testAnUnmeasuredRodCountsAsUsualForTheMonth() throws {
        let date = day("2026-06-02")
        XCTAssertEqual(try estimate(date, rod(date, 14_000, readings: 60)).middle, 14_000 * 0.93, accuracy: 5)
        // Before the rod's history there is nothing to go by.
        XCTAssertEqual(try estimate(date, rod(date.adding(3), 14_000)).middle, 14_000, accuracy: 5)
    }

    func testDailyTotalsLackTheInvertersLosses() throws {
        let date = day("2025-05-15")
        let flows = FlowHistory(hours: log(date.adding(1), solar: 0), totals: [date: solar(9760)])
        XCTAssertEqual(try XCTUnwrap(PanelHeat(flows).estimate(from: date.start, to: date.adding(1).start)).middle, 2800, accuracy: 1)
    }

    func testDarkDaysAddNothingAndMissingOnesAreUnknown() throws {
        let first = day("2025-01-01")
        let heat = PanelHeat(FlowHistory(totals: [first: solar(1000), first.adding(2): solar(4880)]))
        XCTAssertEqual(try XCTUnwrap(heat.estimate(from: first.start, to: first.adding(1).start)).middle, 0)
        XCTAssertNil(heat.estimate(from: first.adding(1).start, to: first.adding(2).start))
        XCTAssertNil(heat.estimate(from: first.adding(-9).start, to: first.start))
        XCTAssertNil(PanelHeat().estimate(from: 0, to: 1))
        // The threshold counts for each day, not for the whole stretch.
        XCTAssertGreaterThan(try XCTUnwrap(heat.estimate(from: first.start, to: first.adding(3).start)).middle, 700)
    }
}
