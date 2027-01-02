import XCTest
@testable import FeynmanCore

private func day(_ text: String) -> LocalDay { LocalDay(text)! }
private func reading(_ name: String, _ litres: Double) -> OilEntry { OilEntry(id: name, day: day(name), kind: .reading, litres: litres) }

final class HeatTests: XCTestCase {
    /// Ten days of water. The burner runs from three in the morning, twice as long on the second day as on the first, and never again.
    private func water(missing: Range<Int> = 0..<0) -> RodHistory {
        var series = RodSeries(), samples: [Int: RodSample] = [:]
        let first = Int(day("2026-01-01").start / 900)
        for index in 0..<960 where !missing.contains(index) {
            let runs = (12..<16).contains(index) || (108..<116).contains(index)
            let since = index < 96 ? index - 11 : index - 107
            samples[first + index] = RodSample(wattHours: index == 500 ? 700 : 0, waterC: runs ? 20 + 6 * Double(since) : 20)
        }
        series.merge(samples)
        return RodHistory(series)
    }

    private let readings = [reading("2025-12-22", 0), reading("2026-01-01", 100), reading("2026-01-11", 106)]

    func testOilFollowsTheBurner() {
        let oil = OilHistory(readings, water: water())
        XCTAssertEqual(oil.used(from: day("2026-01-01").start, to: day("2026-01-02").start)!, 2, accuracy: 0.001)
        XCTAssertEqual(oil.used(from: day("2026-01-02").start, to: day("2026-01-03").start)!, 4, accuracy: 0.001)
        XCTAssertEqual(oil.used(from: day("2026-01-03").start, to: day("2026-01-11").start)!, 0, accuracy: 0.001)
        // Before the water's history it is still even.
        XCTAssertEqual(oil.used(from: day("2025-12-22").start, to: day("2025-12-23").start)!, 10, accuracy: 0.001)
        XCTAssertEqual(oil.months.map(\.litres).reduce(0, +), 106, accuracy: 0.001)
    }

    func testOnlyOilThatNeitherMeterNorWaterShowIsEstimated() throws {
        let oil = OilHistory(readings, water: water())
        func bar(_ from: String, _ to: String) throws -> OilBar { try XCTUnwrap(oil.bar(from: day(from).start, to: day(to).start)) }
        let whole = try bar("2025-12-22", "2026-01-11")
        XCTAssertFalse(whole.isEstimated)
        XCTAssertEqual(whole.estimatedRange, 106...106)
        let single = try bar("2026-01-01", "2026-01-02")
        // The burner shows in the water's temperature.
        XCTAssertFalse(single.isEstimated)
        XCTAssertEqual(single.estimatedLitres, 0)
        // One whole stretch, and a part of the one before.
        let mixed = try bar("2025-12-31", "2026-01-11")
        XCTAssertEqual(mixed.estimatedLitres, 10, accuracy: 0.001)
        XCTAssertEqual(mixed.estimatedRange.upperBound, 16 + 10 / 3, accuracy: 0.001)
        let around = try XCTUnwrap(oil.readings(around: day("2026-01-03").start, day("2026-01-04").start))
        XCTAssertEqual(around.first, day("2026-01-01"))
        XCTAssertEqual(around.last, day("2026-01-11"))
        XCTAssertEqual(around.litres, 6)
        XCTAssertNil(oil.readings(around: day("2026-01-10").start, day("2026-01-12").start))
    }

    func testOilIsEvenWhereTheBurnerWasMostlyMissed() {
        let oil = OilHistory([reading("2026-01-01", 0), reading("2026-01-11", 200)], water: water())
        XCTAssertEqual(oil.used(from: day("2026-01-01").start, to: day("2026-01-02").start)!, 20, accuracy: 0.001)
    }

    func testOilIsEvenWhereTheWaterIsUnknown() {
        let oil = OilHistory(readings, water: water(missing: 192..<300))
        XCTAssertEqual(oil.used(from: day("2026-01-01").start, to: day("2026-01-02").start)!, 0.6, accuracy: 0.001)
    }

    private let inJanuary = [reading("2026-01-01", 0), reading("2026-01-02", 1.5)]

    func testEstimatesTheOilSinceTheLastReading() {
        let oil = OilHistory(inJanuary, water: water()), estimate = oil.estimate!
        // The whole day of the reading counts as after it: two hours.
        XCTAssertGreaterThan(estimate.litres, 1)
        XCTAssertEqual(estimate.knownShare, 1)
        let early = OilHistory([inJanuary[0]] + [reading("2026-01-01", 0)], water: water())
        let hours = water().burner(from: day("2026-01-01").start, to: day("2026-01-11").start)
        XCTAssertEqual(hours.hours, 3)
        // A new house begins with half a litre an hour and up to as much again in the cold.
        XCTAssertEqual(early.estimate!.litres, 0.5 * hours.hours + 0.5 * hours.cold, accuracy: 0.001)
        XCTAssertEqual(early.estimate!.range.upperBound - early.estimate!.litres, 0.16 * 20, accuracy: 0.001)
        var later = RodSeries()
        let first = Int(day("2026-01-01").start / 900)
        later.merge(Dictionary(uniqueKeysWithValues: (0..<480).map { index in
            let run = [12, 300].first { ($0..<$0 + 4).contains(index) }
            return (first + index, RodSample(wattHours: 0, waterC: run.map { 26 + 6 * Double(index - $0) } ?? 20))
        }))
        let history = OilHistory(inJanuary, water: RodHistory(later)), rate = history.estimate!.litres
        XCTAssertGreaterThan(rate, 0.5)
        XCTAssertLessThan(rate, 1.5)
        XCTAssertEqual(history.used(from: day("2026-01-04").start, to: day("2026-01-05").start)!, rate, accuracy: 0.001)
        XCTAssertEqual(history.days.map(\.openLitres).reduce(0, +), rate, accuracy: 0.001)
        XCTAssertEqual(history.years.last!.litres - history.bar(from: day("2026-01-01").start, to: day("2026-01-06").start)!.openLitres, 1.5, accuracy: 0.001)
        XCTAssertEqual(history.years.last!.litres, 1.5 + rate, accuracy: 0.001)
        XCTAssertEqual(history.last, day("2026-01-02"))
    }

    func testReadingsCalibrateTheEstimate() {
        // Each day burns for eight hours, and each hour needs 1.5 litres.
        var series = RodSeries()
        let first = Int(day("2026-01-01").start / 900)
        series.merge(Dictionary(uniqueKeysWithValues: (0..<96 * 60).map { index in
            let run = index % 96
            return (first + index, RodSample(wattHours: 0, waterC: run < 32 ? 26 + 6 * Double(min(run, 5)) + 0.1 * Double(run) : 20))
        }))
        let readings = (0...5).map { OilEntry(id: "\($0)", day: day("2026-01-01").adding($0 * 10), kind: .reading, litres: Double($0) * 120) }
        let oil = OilHistory(readings, water: RodHistory(series))
        XCTAssertEqual(oil.estimate!.litres, 10 * 8 * 1.5, accuracy: 5)
    }

    func testANewReadingReplacesTheEstimate() {
        let oil = OilHistory(inJanuary + [reading("2026-01-11", 9)], water: water())
        XCTAssertNil(oil.estimate)
        XCTAssertEqual(oil.used(from: 0, to: 4e9), 9)
    }

    func testDoesNotEstimateFromAFewReadings() {
        XCTAssertNil(OilHistory(inJanuary, water: water(missing: 200..<800)).estimate)
    }

    /// The burner starts at seven each day and keeps the water hot until two in the afternoon.
    private func mornings(_ count: Int, missing: Range<Int> = 0..<0) -> RodHistory {
        var series = RodSeries()
        let first = Int(day("2026-01-01").start / 900)
        series.merge(Dictionary(uniqueKeysWithValues: (0..<96 * count - 40).filter { !missing.contains($0) }.map { index in
            let run = index % 96 - 28
            return (first + index, RodSample(wattHours: 0, waterC: (0..<28).contains(run) ? min(60, 30 + 6 * Double(run)) + 0.05 * Double(run) : 24))
        }))
        return RodHistory(series)
    }

    func testEveryHourOfTheBurnerInTheWaterHasABar() {
        let water = mornings(5), start = day("2026-01-01").start, last = day("2026-01-05")
        let before = [reading("2026-01-01", 0), reading("2026-01-03", 14)]
        func entered(_ hour: Double?) -> OilEntry { OilEntry(id: "last", day: last, kind: .reading, litres: 30, time: hour.map { last.start + $0 * 3600 }) }
        for readings in [before, before + [entered(nil)], before + [entered(9.1)], before + [entered(14.2)]] {
            let oil = OilHistory(readings, water: water)
            for hour in stride(from: start, to: water.end!, by: 3600) {
                let burnt = water.burner(from: hour, to: hour + 3600).hours, bar = oil.bar(from: hour, to: hour + 3600)
                XCTAssertEqual(burnt > 0, (bar?.litres ?? 0) > 0.001, "\(readings.count) \((hour - start) / 3600)")
                XCTAssertEqual(bar?.estimatedLitres ?? 0, 0, accuracy: 0.001)
            }
        }
    }

    func testOilWithoutReadingsOfTheWaterIsEstimated() {
        let oil = OilHistory([reading("2026-01-01", 0), reading("2026-01-03", 14)], water: mornings(5, missing: 96 + 30..<96 + 80))
        let second = oil.bar(from: day("2026-01-02").start, to: day("2026-01-03").start)!
        XCTAssertGreaterThan(second.estimatedLitres, 0.5 * second.litres)
        // The meter knows the sum.
        XCTAssertEqual(oil.bar(from: day("2026-01-01").start, to: day("2026-01-03").start)!.estimatedLitres, 0)
    }

    func testTheTimeOfAReadingCountsOnlyOnItsDay() throws {
        var entry = OilEntry(id: "a", day: day("2026-01-05"), kind: .reading, litres: 1, time: day("2026-01-05").start + 3600)
        XCTAssertEqual(entry.moment, entry.time)
        XCTAssertEqual(try JSONDecoder().decode(OilEntry.self, from: JSONEncoder().encode(entry)), entry)
        entry.day = day("2026-01-04")
        XCTAssertEqual(entry.moment, day("2026-01-04").start)
    }

    func testPartOfADayGetsThePanelsHeatBySunshine() {
        let date = day("2026-06-02")
        func heat(_ flows: FlowHistory, _ hours: ClosedRange<Double>) -> Double? {
            HeatBar(from: date.start + hours.lowerBound * 3600, to: date.start + hours.upperBound * 3600, oil: OilHistory(), rod: RodHistory(), panels: PanelHeat(flows)).panels?.middle
        }
        let rows = [(10.0, 1000.0), (11, 4000), (12, 6000), (13, 6000), (14, 3000)].flatMap { (hour: Double, watts: Double) -> [LogRow] in
            (1...12).map { LogRow(time: Date(timeIntervalSince1970: date.start + hour * 3600 + Double($0) * 300), solarW: watts, houseFromSolarW: watts, inverterW: watts, houseW: watts) }
        }
        var log = HourlySeries()
        log.merge(FlowSum.bins(rows, seconds: 3600))
        let logged = FlowHistory(hours: log)
        // 20 kWh less the weak light, by what each hour has above a third of the best one: 0, 2, 4, 4 and 1.
        XCTAssertEqual(heat(logged, 0...24)!, 6800, accuracy: 20)
        XCTAssertEqual(heat(logged, 10...11)!, 0, accuracy: 1)
        XCTAssertEqual(heat(logged, 12...13)!, 6800 * 4 / 11, accuracy: 20)
        XCTAssertEqual(heat(logged, 12...12.5)!, 6800 * 2 / 11, accuracy: 20)
        XCTAssertEqual(heat(logged, 20...21)!, 0, accuracy: 1)
        var amounts = EnergyAmounts()
        amounts.solar = 20_000
        amounts.houseFromSolar = 20_000
        // Without hours it follows the sun's height.
        let total = FlowHistory(totals: [date: amounts])
        XCTAssertEqual(heat(total, 0...6)!, 0, accuracy: 1)
        XCTAssertGreaterThan(heat(total, 13...14)!, 1.5 * heat(total, 9...10)!)
        XCTAssertEqual(heat(total, 0...13)! + heat(total, 13...24)!, heat(total, 0...24)!, accuracy: 1)
    }

    func testPanelsAreOnlyUnseenWithoutReadingsInDaylight() {
        var amounts = EnergyAmounts()
        amounts.solar = 20_000
        amounts.houseFromSolar = 20_000
        let date = day("2026-06-02"), panels = PanelHeat(FlowHistory(totals: [date: amounts]))
        func unseen(_ missing: Range<Int>) -> Double {
            var series = RodSeries()
            let first = Int(date.start / 900)
            series.merge(Dictionary(uniqueKeysWithValues: (0..<96).filter { !missing.contains($0) }.map { (first + $0, RodSample(wattHours: 0, waterC: 40)) }))
            let bar = HeatBar(from: date.start, to: date.adding(1).start, oil: OilHistory(), rod: RodHistory(series), panels: panels)
            return bar.unseenPanelsWh / bar.panels!.middle
        }
        XCTAssertEqual(unseen(0..<0), 0)
        // At night it doesn't matter.
        XCTAssertEqual(unseen(4..<20), 0)
        XCTAssertEqual(unseen(40..<60), 0.4, accuracy: 0.1)
        XCTAssertEqual(unseen(1..<95), 1)
        let without = HeatBar(from: date.start, to: date.adding(1).start, oil: OilHistory(), rod: RodHistory(), panels: panels)
        XCTAssertEqual(without.unseenPanelsWh, without.panels!.middle)
    }

    func testAddsTheHeatOfBothSources() {
        let water = water(), oil = OilHistory(readings, water: water)
        let bars = HeatBar.bars(.months, in: Viewport(day("2025-12-01")...day("2026-01-31")), oil: oil, rod: water)
        XCTAssertEqual(bars.map(\.day), [day("2025-12-01"), day("2026-01-01")])
        XCTAssertEqual(bars[0].burnerWh!, 850_000, accuracy: 1)
        XCTAssertNil(bars[0].rodWh)
        XCTAssertEqual(bars[1].burnerWh!, 51_000, accuracy: 1)
        XCTAssertEqual(bars[1].rodWh, 700)
        XCTAssertNil(HeatBar(from: 0, to: 1, oil: OilHistory(), rod: RodHistory()).burnerWh)
    }
}
