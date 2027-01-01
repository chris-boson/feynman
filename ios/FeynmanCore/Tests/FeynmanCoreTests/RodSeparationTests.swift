import XCTest
@testable import FeynmanCore

private func day(_ text: String) -> LocalDay { LocalDay(text)! }

final class RodSeparationTests: XCTestCase {
    private let noon = day("2026-06-02").start + 12 * 3600
    private let prices = EnergyPrices(tariffs: [Tariff(perKWh: 0.4)], feedInPerKWh: 0.1, oilPerLitre: 1.7)

    /// One hour of constant power.
    private func hour(solar: Double = 0, battery: Double = 0, grid: Double = 0) -> HourlySeries {
        let rows = (1...12).map {
            LogRow(
                time: Date(timeIntervalSince1970: noon + Double($0) * 300), solarW: solar, houseFromBatteryW: battery,
                houseFromSolarW: solar, houseFromGridW: grid, inverterW: solar + battery, houseW: solar + battery + grid
            )
        }
        var series = HourlySeries()
        series.merge(FlowSum.bins(rows, seconds: 3600))
        return series
    }

    private func rod(_ wattHours: Double, at time: Double? = nil) -> RodHistory {
        let first = Int((time ?? noon) / 900)
        var series = RodSeries()
        series.merge(Dictionary(uniqueKeysWithValues: (0..<4).map { (first + $0, RodSample(wattHours: wattHours / 4)) }))
        return RodHistory(series)
    }

    private func cost(_ history: FlowHistory) throws -> CostSum {
        try XCTUnwrap(CostSeries(history, prices)).sum(from: noon, to: noon + 3600)
    }

    func testTheRodIsNoPartOfTheHouse() {
        let history = FlowHistory(hours: hour(solar: 2000, battery: 500, grid: 500), rod: rod(2400))
        let amounts = history.sum(from: noon, to: noon + 3600).amounts
        XCTAssertEqual(amounts.rodFromSolar, 2000, accuracy: 1)
        XCTAssertEqual(amounts.rodFromBattery, 400, accuracy: 1)
        XCTAssertEqual(amounts.rodFromGrid, 0, accuracy: 1)
        XCTAssertEqual(amounts.house, 600, accuracy: 1)
        XCTAssertEqual(amounts.solarToBattery, 0, accuracy: 1)
        XCTAssertEqual(amounts.bought, 500, accuracy: 1)
        XCTAssertEqual(history.power(.hours, in: Viewport(start: noon, end: noon + 3600), fine: FineSeries())[1].rodW ?? 0, 2400, accuracy: 1)
    }

    func testTheRodIsStackedBetweenSolarAndBattery() {
        let point = FlowHistory(hours: hour(solar: 2000, battery: 500, grid: 500), rod: rod(2400))
            .power(.hours, in: Viewport(start: noon, end: noon + 3600), fine: FineSeries())[1]
        for (part, watts) in [0.0, 2400, 100, 500, 0, 0].enumerated() { XCTAssertEqual(Double(point.watts![part]), watts, accuracy: 1) }
    }

    func testTenMinutesAreWithoutTheRodToo() {
        let rows = (1...12).map {
            LogRow(time: Date(timeIntervalSince1970: noon + Double($0) * 300), solarW: 3000, houseFromSolarW: 3000, inverterW: 3000, houseW: 3000)
        }
        var fine = FineSeries()
        fine.set(LocalDay(seconds: noon), rows)
        let points = FlowHistory(hours: hour(solar: 3000), rod: rod(2400)).power(.tenMinutes, in: Viewport(start: noon, end: noon + 3600), fine: fine)
        XCTAssertEqual(points[3].watts![0], 600, accuracy: 1)
        XCTAssertEqual(points[3].watts![1], 2400, accuracy: 1)
        XCTAssertEqual(points[3].rodW ?? 0, 2400, accuracy: 1)
        XCTAssertNil(FlowHistory(hours: hour(solar: 3000)).power(.tenMinutes, in: Viewport(start: noon, end: noon + 3600), fine: fine)[3].rodW)
    }

    func testTheCarIsAPartOfTheOtherUse() {
        let point = FlowHistory(hours: hour(solar: 2000, grid: 6000), rod: rod(1000))
            .power(.hours, in: Viewport(start: noon, end: noon + 3600), fine: FineSeries())[1]
        // It was recognized as 7750 W, but only so much is left beside the rod.
        XCTAssertEqual(point.carW, 7000, accuracy: 1)
        XCTAssertEqual(point.rodW ?? 0, 1000, accuracy: 1)
    }

    func testTheRodNeverUsesMoreThanTheHouse() {
        let amounts = FlowHistory(hours: hour(solar: 1000), rod: rod(1200)).sum(from: noon, to: noon + 3600).amounts
        XCTAssertEqual(amounts.rod, 1000, accuracy: 1)
        XCTAssertEqual(amounts.house, 0, accuracy: 1)
    }

    func testSolarInTheRodIsWorthTheOilItReplaces() throws {
        let sum = try cost(FlowHistory(hours: hour(solar: 2000, grid: 500), rod: rod(1700)))
        XCTAssertEqual(sum.rod.wattHours, 1700, accuracy: 1)
        XCTAssertEqual(sum.rod.litres, 0.2, accuracy: 0.001)
        XCTAssertEqual(sum.rod.oil, 0.34, accuracy: 0.001)
        XCTAssertEqual(sum.rod.electricity, 0.17, accuracy: 0.001)
        XCTAssertEqual(sum.rod.saved, 0.17, accuracy: 0.001)
        // 800 Wh for the house, and oil for the rest.
        XCTAssertEqual(sum.withoutSolar, 0.32 + 0.34, accuracy: 0.001)
        XCTAssertEqual(sum.paid, 0.2, accuracy: 0.001)
    }

    func testGridPowerInTheRodCostsMoreThanTheOil() throws {
        let sum = try cost(FlowHistory(hours: hour(grid: 1700), rod: rod(1700)))
        XCTAssertEqual(sum.rod.electricity, 0.68, accuracy: 0.001)
        XCTAssertEqual(sum.rod.saved, -0.34, accuracy: 0.001)
        XCTAssertEqual(sum.saved, -0.34, accuracy: 0.001)
    }

    func testBatteryPowerIsWorthWhatItReplaces() throws {
        XCTAssertEqual(try cost(FlowHistory(hours: hour(battery: 1700))).battery.saved, 0.68, accuracy: 0.001)
        XCTAssertEqual(try cost(FlowHistory(hours: hour(battery: 1700), rod: rod(850))).battery.saved, 0.34 + 0.17, accuracy: 0.001)
    }

    func testChargingTheBatteryCostsTheFeedInOrTheGridPrice() throws {
        let rows = (1...12).map {
            LogRow(time: Date(timeIntervalSince1970: noon + Double($0) * 300), solarW: 1000, batteryW: -3000, houseFromGridW: 100, inverterW: -2000, houseW: 100)
        }
        var series = HourlySeries()
        series.merge(FlowSum.bins(rows, seconds: 3600))
        let battery = try cost(FlowHistory(hours: series)).battery
        XCTAssertEqual(battery.charged, 3000, accuracy: 1)
        XCTAssertEqual(battery.charging, 2 * 0.4 + 1 * 0.1, accuracy: 0.001)
        XCTAssertEqual(battery.efficiency ?? -1, 0, accuracy: 0.001)
    }

    func testDailyTotalsLoseTheRodToo() {
        var total = EnergyAmounts()
        total.solar = 6000
        total.houseFromSolar = 5000
        total.houseFromGrid = 3000
        let date = day("2026-05-01"), history = FlowHistory(totals: [date: total], rod: rod(4000, at: date.start + 43200))
        XCTAssertEqual(history.days[0].sum.amounts.house, 4000, accuracy: 1)
        XCTAssertEqual(history.days[0].sum.amounts.rodFromSolar, 4000, accuracy: 1)
        XCTAssertEqual(history.rodCoverage(from: date.start, to: date.adding(1).start), 1.0 / 24, accuracy: 0.001)
    }

    func testDaysKeepTheirFilesButShowTheHouseAlone() throws {
        let rows = (1...12).map { LogRow(time: Date(timeIntervalSince1970: noon + Double($0) * 300), houseFromSolarW: 3000, inverterW: 3000, houseW: 3000) }
        let stored = EnergyDay(day: day("2026-06-02"), rows: rows), history = FlowHistory(hours: hour(solar: 3000), rod: rod(2000))
        let separated = stored.separated(from: rod(2000), history.days[0].sum)
        XCTAssertEqual(separated.amounts.house, 1000, accuracy: 1)
        XCTAssertEqual(separated.houseByHour[12], 1000, accuracy: 1)
        XCTAssertTrue(separated.isRodKnown)
        XCTAssertEqual(stored.separated(from: RodHistory(), history.days[0].sum), stored)
        // Files from earlier versions know nothing about the rod.
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(separated)) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["day", "coverage", "amounts", "houseByHour", "solarByHour"])
        XCTAssertEqual(try JSONDecoder().decode(EnergyDay.self, from: JSONEncoder().encode(stored)), stored)
    }
}

final class BatteryTests: XCTestCase {
    private let first = day("2026-06-02")

    /// Percentages and watts, one row each five minutes from midnight.
    private func rows(_ values: [(Double, Double)], from start: Double) -> [LogRow] {
        values.enumerated().map { LogRow(time: Date(timeIntervalSince1970: start + Double($0 + 1) * 300), batteryW: $1.1, batteryPercent: $1.0) }
    }

    func testMeasuresFromFullToEmptyAcrossMidnight() {
        var log = BatteryLog()
        let evening = first.adding(1).start - 3 * 300
        log.add(first, rows([(100, -500), (80, 12000), (60, 12000)], from: evening))
        log.add(first.adding(1), rows([(40, 12000), (41, -1200), (5, 12000), (4, 12000)], from: first.adding(1).start))
        // 3900 Wh for 95 of 100 percent, because it counts as empty at 5.
        XCTAssertEqual(log.discharges.count, 1)
        XCTAssertEqual(log.discharges.first?.wattHours ?? 0, 3900 / 0.95, accuracy: 0.01)
        XCTAssertEqual(log.days.count, 2)
    }

    func testSkipsRunsWithSunOrGaps() {
        var log = BatteryLog()
        log.add(first, rows([(100, 0), (50, 12000), (60, -6000), (5, 12000)], from: first.start))
        XCTAssertTrue(log.discharges.isEmpty)
        log.add(first.adding(1), rows([(100, 0)], from: first.adding(1).start) + rows([(5, 12000)], from: first.adding(1).start + 7200))
        XCTAssertTrue(log.discharges.isEmpty)
    }

    private func capacity(_ values: [Double]) -> BatteryCapacity {
        BatteryCapacity(values.enumerated().map { BatteryDischarge(time: Double($0) * 100, wattHours: $1) }, modules: [])
    }

    func testTheTrendIsTheMiddleOfTheFiveAround() {
        XCTAssertEqual(capacity([7, 1, 6, 6, 5, 5, 5]).trend.map(\.wattHours), [6, 6, 6, 5, 5, 5, 5])
        XCTAssertEqual(capacity([7, 5]).trend.map(\.wattHours), [6, 6])
        XCTAssertTrue(capacity([]).trend.isEmpty)
    }

    func testTheCapacityFollowsTheDatesAndIsInterpolatedBetweenDischarges() throws {
        // The trend is 7, 6.5, 6, 5.5, 5.
        let capacity = capacity([8, 7, 6, 5, 5])
        XCTAssertEqual(capacity.trend.map(\.wattHours), [7, 6.5, 6, 5.5, 5])
        let between = try XCTUnwrap(capacity.estimate(from: 120, to: 160, now: 1000))
        XCTAssertEqual(between.wattHours, 6.3, accuracy: 0.0001)
        XCTAssertEqual(between.count, 0)
        let around = try XCTUnwrap(capacity.estimate(from: 100, to: 300, now: 1000))
        XCTAssertEqual(around.wattHours, 6, accuracy: 0.0001)
        XCTAssertEqual(around.count, 3)
        // Before the first there is nothing to go by, and time that hasn't come doesn't count.
        XCTAssertNil(capacity.estimate(from: -200, to: -100, now: 1000))
        XCTAssertEqual(try XCTUnwrap(capacity.estimate(from: -200, to: 100, now: 1000)).wattHours, 6.75, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(capacity.estimate(from: 300, to: 4000, now: 400)).wattHours, 5.25, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(capacity.estimate(from: 500, to: 600, now: 1000)).wattHours, 5)
        XCTAssertNil(capacity.estimate(from: 2000, to: 3000, now: 1000))
        XCTAssertNil(BatteryCapacity().estimate(from: 0, to: 100, now: 1000))
    }

    func testBeforeTheFirstDischargeTheModulesAreAssumedToAgeEvenly() throws {
        let first = BatteryDischarge(time: 2000, wattHours: 1300)
        // 1000 Wh for 2000 seconds and 500 Wh for 1000 lost 200 Wh.
        let capacity = BatteryCapacity([first], modules: [.init(since: 0, wattHours: 1000), .init(since: 1000, wattHours: 500)])
        let lines = capacity.assumed
        XCTAssertEqual(lines.map { $0.map(\.time) }, [[0, 999], [1000, 1999]])
        XCTAssertEqual(lines[0][0].wattHours, 1000, accuracy: 0.01)
        XCTAssertEqual(lines[0][1].wattHours, 920, accuracy: 0.1)
        XCTAssertEqual(lines[1][0].wattHours, 1420, accuracy: 0.1)
        XCTAssertEqual(lines[1][1].wattHours, 1300, accuracy: 0.2)

        let early = try XCTUnwrap(capacity.estimate(from: -500, to: 500, now: 9000))
        XCTAssertEqual(early.wattHours, 980, accuracy: 0.1)
        XCTAssertEqual(early.whenNew, 1000, accuracy: 0.1)
        XCTAssertTrue(early.isPartlyAssumed)
        let across = try XCTUnwrap(capacity.estimate(from: 0, to: 2000, now: 9000))
        XCTAssertEqual(across.wattHours, (960 + 1360) / 2, accuracy: 1)
        XCTAssertEqual(across.whenNew, 1250, accuracy: 1)
        XCTAssertFalse(try XCTUnwrap(capacity.estimate(from: 2000, to: 3000, now: 9000)).isPartlyAssumed)
        XCTAssertNil(capacity.estimate(from: -500, to: -100, now: 9000))
        XCTAssertTrue(BatteryCapacity().assumed.isEmpty)
    }
}
