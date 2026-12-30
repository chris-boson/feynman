import XCTest
@testable import FeynmanCore

private func day(_ text: String) -> LocalDay { LocalDay(text)! }

/// 1 kW from the sun and 500 W from the grid into the house, 200 W fed in, all day long.
private func hours(_ names: String...) -> HourlySeries {
    var series = HourlySeries()
    for name in names {
        let start = day(name).start, count = Int((day(name).adding(1).start - start) / 300)
        let rows = (1...count).map {
            LogRow(
                time: Date(timeIntervalSince1970: start + Double($0) * 300), solarW: 1200, batteryPercent: 50,
                houseFromSolarW: 1000, houseFromGridW: 500, inverterW: 1200, houseW: 1500
            )
        }
        series.merge(FlowSum.bins(rows, seconds: 3600))
    }
    return series
}

final class CostTests: XCTestCase {
    private let old = Tariff(perKWh: 0.5, isEstimate: true)
    private let new = Tariff(from: day("2026-06-01"), perKWh: 0.4, night: Tariff.Night(perKWh: 0.1, fromHour: 0, untilHour: 6), perMonth: 30)

    private func cost(_ history: FlowHistory, _ prices: EnergyPrices, _ first: String, _ end: String) throws -> CostSum {
        try XCTUnwrap(CostSeries(history, prices)).sum(from: day(first).start, to: day(end).start)
    }

    func testCountsNightAndStandingChargeSeparately() throws {
        let sum = try cost(FlowHistory(hours: hours("2026-06-01")), EnergyPrices(tariffs: [old, new], feedInPerKWh: 0.1), "2026-06-01", "2026-06-02")
        XCTAssertEqual(sum.normalWattHours, 9000, accuracy: 5)
        XCTAssertEqual(sum.nightWattHours, 3000, accuracy: 5)
        XCTAssertEqual(sum.normal, 3.6, accuracy: 0.01)
        XCTAssertEqual(sum.night, 0.3, accuracy: 0.01)
        XCTAssertEqual(sum.standing, 1, accuracy: 0.001)
        XCTAssertEqual(sum.paid, 4.9, accuracy: 0.01)
        XCTAssertEqual(sum.withoutSolar, 10.8 + 0.9 + 1, accuracy: 0.01)
        XCTAssertEqual(sum.fedIn, 0.48, accuracy: 0.01)
        XCTAssertEqual(sum.saved, sum.withoutSolar - sum.paid + sum.fedIn, accuracy: 0.0001)
        XCTAssertFalse(sum.isEstimate)
    }

    func testEachDayHasThePriceOfItsTime() throws {
        let history = FlowHistory(hours: hours("2026-05-31", "2026-06-01")), prices = EnergyPrices(tariffs: [new, old])
        let before = try cost(history, prices, "2026-05-31", "2026-06-01")
        XCTAssertEqual(before.paid, 6, accuracy: 0.01)
        XCTAssertEqual(before.nightWattHours, 0)
        XCTAssertTrue(before.isEstimate)
        XCTAssertFalse(try cost(history, prices, "2026-06-01", "2026-06-02").isEstimate)
        XCTAssertTrue(try cost(history, prices, "2026-05-31", "2026-06-02").isEstimate)
    }

    func testTheFirstPriceAlsoCountsForEarlierDays() throws {
        XCTAssertEqual(try cost(FlowHistory(hours: hours("2026-05-31")), EnergyPrices(tariffs: [new]), "2026-05-31", "2026-06-01").night, 0.3, accuracy: 0.01)
    }

    func testDailyTotalsCountWithAFlatPrice() throws {
        var total = EnergyAmounts()
        total.houseFromSolar = 6000
        total.houseFromGrid = 4000
        total.bought = 4000
        let history = FlowHistory(hours: hours("2026-05-31"), totals: [day("2026-05-29"): total])
        let sum = try cost(history, EnergyPrices(tariffs: [old]), "2026-05-29", "2026-05-31")
        XCTAssertEqual(sum.paid, 2, accuracy: 0.001)
        XCTAssertEqual(sum.saved, 3, accuracy: 0.001)
    }

    func testNightPriceOnADailyTotalIsAnEstimate() throws {
        var total = EnergyAmounts()
        total.houseFromGrid = 24000
        total.bought = 24000
        let sum = try cost(FlowHistory(totals: [day("2026-06-02"): total]), EnergyPrices(tariffs: [new]), "2026-06-02", "2026-06-03")
        XCTAssertEqual(sum.nightWattHours, 6000, accuracy: 1)
        XCTAssertTrue(sum.isEstimate)
    }

    func testNightFollowsTheClock() throws {
        // The clock went back on 25 October 2026, so that night had an hour more.
        let history = FlowHistory(hours: hours("2026-10-25")), prices = EnergyPrices(tariffs: [new])
        let sum = try cost(history, prices, "2026-10-25", "2026-10-26")
        XCTAssertEqual(sum.nightWattHours, 3500, accuracy: 5)
        XCTAssertEqual(sum.normalWattHours, 9000, accuracy: 5)
    }

    func testChargesNothingForTimeThatHasNotCome() throws {
        let start = day("2026-06-01").start
        var morning = HourlySeries()
        morning.merge([Int(start / 3600): hours("2026-06-01")[Int(start / 3600)]])
        let series = try XCTUnwrap(CostSeries(FlowHistory(hours: morning), EnergyPrices(tariffs: [new])))
        XCTAssertEqual(series.sum(from: start, to: start + 86400).standing, 1.0 / 24, accuracy: 0.001)
        XCTAssertEqual(series.sum(from: start + 7200, to: start + 86400), CostSum())
        XCTAssertFalse(CostSum().hasValues)
    }

    func testNightCanSpanMidnight() {
        let night = Tariff.Night(perKWh: 0.1, fromHour: 22, untilHour: 6)
        XCTAssertEqual((0..<24).filter(night.contains), [0, 1, 2, 3, 4, 5, 22, 23])
    }

    func testNeedsAPrice() {
        XCTAssertNil(CostSeries(FlowHistory(hours: hours("2026-06-01")), EnergyPrices()))
    }

    func testReadsNumbersWithEitherDecimalSign() {
        XCTAssertEqual(EnergyPrices.number(" 0,25 "), 0.25)
        XCTAssertEqual(EnergyPrices.number("0.25"), 0.25)
        XCTAssertNil(EnergyPrices.number(""))
        XCTAssertNil(EnergyPrices.number("-1"))
        XCTAssertNil(EnergyPrices.number("1,2,3"))
        XCTAssertNil(EnergyPrices.number("nan"))
    }

    func testFormatsMoney() {
        XCTAssertEqual(Format.money(3.456), "€3.46")
        XCTAssertEqual(Format.money(1234.6), "€1,235")
        XCTAssertEqual(Format.money(-2), "−€2.00")
        XCTAssertEqual(Format.money(-0.001), "€0.00")
        XCTAssertEqual(Format.money(nil), "–")
    }

    func testTheCarsSolarCostsWhatItWouldHaveEarned() throws {
        let start = day("2026-06-02").start
        let rows = (1...12).map {
            LogRow(time: Date(timeIntervalSince1970: start + 12 * 3600 + Double($0) * 300), houseFromSolarW: 6000, houseFromGridW: 2000, inverterW: 6000, houseW: 8000)
        }
        var series = HourlySeries()
        series.merge(FlowSum.bins(rows, seconds: 3600))
        let sum = try cost(FlowHistory(hours: series), EnergyPrices(tariffs: [new], feedInPerKWh: 0.1), "2026-06-02", "2026-06-03")
        XCTAssertEqual(sum.car.wattHours, 7750, accuracy: 2)
        XCTAssertEqual(sum.car.fromSolar, 5812.5, accuracy: 2)
        XCTAssertEqual(sum.car.fromGrid, 1937.5, accuracy: 2)
        XCTAssertEqual(sum.car.euros, 7.75 * (0.25 * 0.4 + 0.75 * 0.1), accuracy: 0.001)
        XCTAssertEqual(sum.car.perKWh!, 0.175, accuracy: 0.001)
        // The night price is as low as the feed-in rate here.
        XCTAssertEqual(sum.car.savedBySolar, 0, accuracy: 0.001)
        let dearer = try cost(FlowHistory(hours: series), EnergyPrices(tariffs: [old], feedInPerKWh: 0.1), "2026-06-02", "2026-06-03")
        XCTAssertEqual(dearer.car.savedBySolar, 5.8125 * 0.4, accuracy: 0.001)
    }

    func testTheCarsNightChargingIsSeparate() throws {
        let start = day("2026-06-02").start
        let rows = (1...12).map { LogRow(time: Date(timeIntervalSince1970: start + 3600 + Double($0) * 300), houseFromGridW: 8000, houseW: 8000) }
        var series = HourlySeries()
        series.merge(FlowSum.bins(rows, seconds: 3600))
        let car = try cost(FlowHistory(hours: series), EnergyPrices(tariffs: [new], feedInPerKWh: 0.1), "2026-06-02", "2026-06-03").car
        XCTAssertEqual(car.fromGridAtNight, 7750, accuracy: 2)
        XCTAssertEqual(car.fromGrid, 0)
        XCTAssertEqual(car.euros, 0.775, accuracy: 0.001)
        XCTAssertNil(CostSum().car.perKWh)
    }
}
