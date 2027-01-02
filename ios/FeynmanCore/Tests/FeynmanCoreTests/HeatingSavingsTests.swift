import XCTest
@testable import FeynmanCore

final class HeatingSavingsTests: XCTestCase {
    private let first = LocalDay("2025-11-01")!

    /// A made-up house that needs a litre for each degree below 20, less a quarter for each kWh of sun, and 40 % of it while nobody is home.
    private func days(_ count: Int, isHome: (Int) -> Bool, burnerHours: (Int) -> Double = { _ in 8 }) -> (days: [HeatingSavings.Day], saved: [Double]) {
        var before: Double?, days: [HeatingSavings.Day] = [], saved: [Double] = []
        for number in 0..<count {
            let outdoor = 3 + 4 * sin(Double(number) / 9), sun = 5 + 4 * abs(sin(Double(number) * 1.7))
            let usual = 20 - (outdoor + (before ?? outdoor)) / 2 - 0.25 * sun
            before = outdoor
            days.append(.init(day: first.adding(number), isHome: isHome(number), isMeasured: true, litres: usual * (isHome(number) ? 1 : 0.4), burnerHours: burnerHours(number), outdoor: outdoor, solarKWh: sun))
            saved.append(isHome(number) ? 0 : usual * 0.6)
        }
        return (days, saved)
    }

    private func saved(_ days: [HeatingSavings.Day]) -> HeatingSavings.Saved? { HeatingSavings([days]).saved(from: first.start, to: first.adding(days.count).start) }

    func testComparesDaysAwayWithUsualOnes() throws {
        let house = days(120) { $0 % 15 < 6 }
        let all = try XCTUnwrap(saved(house.days))
        XCTAssertEqual(all.litres, house.saved.reduce(0, +), accuracy: 0.01)
        XCTAssertEqual(all.daysAway, 72)
        XCTAssertEqual(all.range.lowerBound, 0.65 * all.litres, accuracy: 0.01)
        let week = try XCTUnwrap(HeatingSavings([house.days]).saved(from: first.adding(6).start, to: first.adding(8).start))
        XCTAssertEqual(week.litres, house.saved[6] + house.saved[7], accuracy: 0.01)
        XCTAssertEqual(week.range.upperBound - week.litres, 15, accuracy: 0.01)
        XCTAssertNil(HeatingSavings([house.days]).saved(from: first.start, to: first.adding(3).start))
    }

    func testNeedsEnoughDaysAtHome() {
        XCTAssertNil(saved(days(60) { $0 < 30 }.days))
        XCTAssertNil(saved(days(60) { $0 % 20 < 6 }.days))
    }

    func testCountsDaysOfTheHeatingSeasonWithoutData() {
        let start = Int(LocalDay("2026-04-20")!.start / 3600)
        var log = HourlySeries()
        log.merge(Dictionary(uniqueKeysWithValues: (start..<start + 24 * 5).map { ($0, FlowSum()) }))
        let savings = HeatingSavings(FlowHistory(hours: log), HeatConditions(), oil: OilHistory(), water: RodHistory(), today: LocalDay("2026-05-10")!)
        XCTAssertEqual(savings.unknown(from: LocalDay("2026-04-01")!.start, to: LocalDay("2026-06-01")!.start), .init(unsure: 0, missing: 11))
    }

    func testLeavesOutAHeatingThatWasOff() throws {
        let house = days(120, isHome: { $0 % 15 < 5 }, burnerHours: { (95..<105).contains($0) ? 0 : 8 })
        XCTAssertEqual(try XCTUnwrap(saved(house.days)).daysAway, 70)
    }
}
