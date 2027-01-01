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

    func testOilIsEvenWhereTheBurnerWasMostlyMissed() {
        let oil = OilHistory([reading("2026-01-01", 0), reading("2026-01-11", 200)], water: water())
        XCTAssertEqual(oil.used(from: day("2026-01-01").start, to: day("2026-01-02").start)!, 20, accuracy: 0.001)
    }

    func testOilIsEvenWhereTheWaterIsUnknown() {
        let oil = OilHistory(readings, water: water(missing: 200..<300))
        XCTAssertEqual(oil.used(from: day("2026-01-01").start, to: day("2026-01-02").start)!, 0.6, accuracy: 0.001)
    }

    func testEstimatesThePanelsForWholeDaysOnly() {
        var amounts = EnergyAmounts()
        amounts.solar = 20_000
        amounts.houseFromSolar = 20_000
        let date = day("2026-06-02"), panels = PanelHeat(FlowHistory(totals: [date: amounts]))
        func heat(_ hours: ClosedRange<Double>) -> PanelHeat.Estimate? {
            HeatBar(from: date.start + hours.lowerBound * 3600, to: date.start + hours.upperBound * 3600, oil: OilHistory(), rod: RodHistory(), panels: panels).panels
        }
        XCTAssertNotNil(heat(0...24))
        XCTAssertNil(heat(0...6))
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
