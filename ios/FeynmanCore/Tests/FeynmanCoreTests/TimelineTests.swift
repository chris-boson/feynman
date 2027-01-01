import XCTest
@testable import FeynmanCore

private func day(_ text: String) -> LocalDay { LocalDay(text)! }

/// A day with 1 kW from the sun and 500 W from the grid, all of it used in the house.
private func rows(_ name: String) -> [LogRow] {
    (1...Int((day(name).adding(1).start - day(name).start) / 300)).map {
        LogRow(
            time: Date(timeIntervalSince1970: day(name).start + Double($0) * 300), solarW: 1000, batteryPercent: 50,
            houseFromSolarW: 1000, houseFromGridW: 500, inverterW: 1000, houseW: 1500
        )
    }
}

final class FlowSeriesTests: XCTestCase {
    private func series(_ days: String...) -> HourlySeries {
        var series = HourlySeries()
        for day in days { series.merge(FlowSum.bins(rows(day), seconds: 3600)) }
        return series
    }

    func testAddsUpLikeADay() {
        let series = series("2026-06-01")
        let sum = series.sum(from: day("2026-06-01").start, to: day("2026-06-02").start)
        let expected = EnergyDay(day: day("2026-06-01"), rows: rows("2026-06-01")).amounts
        XCTAssertEqual(sum.amounts.house, expected.house, accuracy: 1)
        XCTAssertEqual(sum.amounts.solar, expected.solar, accuracy: 1)
        XCTAssertEqual(sum.amounts.bought, expected.bought, accuracy: 1)
        XCTAssertEqual(sum.hours, 24, accuracy: 0.01)
        XCTAssertEqual(sum.batteryPercent!, 50, accuracy: 0.01)
        XCTAssertEqual(sum.stacked, 36000, accuracy: 5)
    }

    func testCountsPartialHoursInProportion() {
        let start = day("2026-06-01").start
        XCTAssertEqual(series("2026-06-01").sum(from: start + 1800, to: start + 5400).amounts.house, 1500, accuracy: 0.5)
    }

    func testMergesDaysInAnyOrderAndSurvivesTheFile() {
        let series = series("2026-06-03", "2026-06-01")
        XCTAssertEqual(series.slots.count, 72)
        XCTAssertEqual(series.sum(from: day("2026-06-02").start, to: day("2026-06-03").start), FlowSum())
        XCTAssertEqual(HourlySeries(data: series.data), series)
        XCTAssertNil(HourlySeries(data: Data([1, 2, 3])))
    }

    func testBarsFollowTheCalendar() {
        // The clock went back on 25 October 2026, a Sunday.
        let history = FlowHistory(hours: series("2026-10-25", "2026-10-26", "2026-11-01"))
        XCTAssertEqual(history.days.count, 8)
        XCTAssertEqual(history.days[0].sum.hours, 25, accuracy: 0.01)
        XCTAssertEqual(history.weeks.map(\.day), [day("2026-10-19"), day("2026-10-26")])
        XCTAssertEqual(history.months.map(\.day), [day("2026-10-01"), day("2026-11-01")])
        XCTAssertEqual(history.months[0].sum.hours, 49, accuracy: 0.01)
    }

    func testDailyTotalsComeBeforeTheLog() {
        var total = EnergyAmounts()
        total.houseFromGrid = 5000
        total.solar = 8000
        let totals = [day("2026-05-30"): total, day("2026-06-01"): total]
        let history = FlowHistory(hours: series("2026-06-01"), totals: totals)
        XCTAssertEqual(history.days.map(\.day), [day("2026-05-30"), day("2026-05-31"), day("2026-06-01")])
        XCTAssertEqual(history.days[0].sum.amounts.solar, 8000, accuracy: 1)
        // The log knows better.
        XCTAssertEqual(history.days[2].sum.amounts.solar, 24000, accuracy: 5)
        XCTAssertEqual(history.months.map(\.day), [day("2026-05-01"), day("2026-06-01")])
        XCTAssertEqual(history.sum(from: day("2026-05-30").start + 43200, to: day("2026-06-02").start).amounts.solar, 28000, accuracy: 5)
        XCTAssertTrue(history.hasOnlyTotals(at: day("2026-05-30").start + 100))
        XCTAssertFalse(history.hasOnlyTotals(at: day("2026-06-01").start + 100))
    }

    func testFineValuesKnowGapsFromUnloadedDays() {
        var fine = FineSeries()
        fine.set(day("2026-06-01"), Array(rows("2026-06-01").prefix(12)))
        let first = Int(day("2026-06-01").start) / 600
        XCTAssertEqual(fine[first]!.amounts.house, 250, accuracy: 0.1)
        XCTAssertEqual(fine[first + 50], FlowSum())
        XCTAssertNil(fine[first - 1])
    }
}

final class PowerCurveTests: XCTestCase {
    private func history() -> FlowHistory {
        var series = HourlySeries()
        series.merge(FlowSum.bins(rows("2026-06-01"), seconds: 3600))
        return FlowHistory(hours: series)
    }

    func testShowsPowerAndGaps() {
        let start = day("2026-06-01").start
        let points = history().power(.hours, in: Viewport(start: start, end: start + 6 * 3600), fine: FineSeries())
        XCTAssertNil(points.first!.watts)
        XCTAssertEqual(points[1].time, start + 1800)
        XCTAssertEqual(points[1].watts![0], 1000, accuracy: 1)
        XCTAssertEqual(points[1].watts![3], 500, accuracy: 1)
        XCTAssertEqual(points[1].batteryPercent!, 50, accuracy: 0.1)
    }

    func testHourlyMeansStandInForUnloadedDays() {
        let start = day("2026-06-01").start
        let points = history().power(.tenMinutes, in: Viewport(start: start, end: start + 86400), fine: FineSeries())
        XCTAssertEqual(points[10].watts![0], 1000, accuracy: 1)
    }

    func testNeverDrawsMoreThanFits() {
        let start = day("2026-06-01").start
        for days in [0.2, 1, 2.5, 7, 12] {
            let view = Viewport(start: start, end: start + days * 86400)
            XCTAssertLessThan(history().power(Detail(span: view.span), in: view, fine: FineSeries()).count, 370)
        }
    }

    func testScaleUsesRoundSteps() {
        XCTAssertEqual(ChartScale.fitting(3.6).top, 4)
        XCTAssertEqual(ChartScale.fitting(9.1).top, 10)
        XCTAssertEqual(ChartScale.fitting(0).top, 0.25)
        XCTAssertEqual(ChartScale.fitting(1900).top, 2000)
    }
}

final class ViewportTests: XCTestCase {
    private let limits = 0.0...1_000_000.0

    func testStaysInsideTheHistory() {
        let view = Viewport(start: 100_000, end: 200_000)
        XCTAssertEqual(view.moved(by: -500_000, in: limits).start, 0)
        XCTAssertEqual(view.moved(by: 2_000_000, in: limits).end, 1_000_000)
    }

    func testAPeriodThatReachesIntoTheFutureCanOnlyMoveBack() {
        let view = Viewport(start: 900_000, end: 1_100_000)
        XCTAssertEqual(view.moved(by: 50_000, in: limits), view)
        XCTAssertEqual(view.moved(by: -50_000, in: limits).start, 850_000)
    }

    func testZoomKeepsThePlaceUnderTheFingers() {
        let view = Viewport(start: 100_000, end: 200_000)
        let zoomed = view.zoomed(to: 50_000, keeping: 125_000, at: 0.25, in: limits)
        XCTAssertEqual(zoomed.time(at: 0.25), 125_000, accuracy: 0.01)
        XCTAssertEqual(view.zoomed(to: 1, keeping: 150_000, at: 0.5, in: limits).span, Viewport.shortest)
        XCTAssertEqual(view.zoomed(to: 9e9, keeping: 150_000, at: 0.5, in: limits), Viewport(start: 0, end: 1_000_000))
    }

    func testAnimationReachesItsTarget() {
        let a = Viewport(start: 0, end: 100_000), b = Viewport(start: 400_000, end: 900_000)
        XCTAssertEqual(a.blended(to: b, 0), a)
        XCTAssertEqual(a.blended(to: b, 1).start, b.start, accuracy: 0.01)
        XCTAssertEqual(a.blended(to: b, 1).span, b.span, accuracy: 0.01)
    }

    func testTicksFollowTheClock() {
        let normal = TimelineTick.ticks(for: Viewport(day("2026-06-01")...day("2026-06-01")))
        XCTAssertEqual(normal.count, 9)
        XCTAssertEqual(normal[1].label, "3")
        XCTAssertTrue(normal[0].isMajor)
        // A day with 23 hours: six o'clock comes five hours after midnight.
        let short = TimelineTick.ticks(for: Viewport(day("2026-03-29")...day("2026-03-29")))
        XCTAssertEqual(short[2].label, "6")
        XCTAssertEqual(short[2].time - short[0].time, 5 * 3600)
    }

    func testNeverTooManyTicks() {
        let end = day("2026-12-30").start
        for days in [0.2, 1, 2, 4, 7, 12, 31, 75, 180, 366, 600, 2000] {
            let count = TimelineTick.ticks(for: Viewport(start: end - days * 86400, end: end)).count
            XCTAssertTrue((2...26).contains(count), "\(days) days: \(count) ticks")
        }
    }

    func testDetailNeverDrawsMoreThanFits() {
        XCTAssertEqual(Detail(span: 86400), .tenMinutes)
        XCTAssertEqual(Detail(span: 7 * 86400), .hours)
        XCTAssertEqual(Detail(span: 31 * 86400), .days)
        XCTAssertEqual(Detail(span: 366 * 86400), .months)
    }
}
