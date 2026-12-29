import XCTest
@testable import FeynmanCore

final class DayCurveTests: XCTestCase {
    // 14 November 2026, midnight in Berlin.
    private let midnight = LocalDay.calendar.startOfDay(for: LocalDay(year: 2026, month: 11, day: 14).date)

    private func row(_ minutes: Double, _ change: (inout LogRow) -> Void) -> LogRow {
        var row = LogRow(time: midnight.addingTimeInterval(minutes * 60))
        change(&row)
        return row
    }

    func testAveragesAndSplitsThePower() {
        let points = DayCurve.points([
            row(605) { $0.houseFromSolarW = 1000; $0.inverterW = 3000; $0.batteryW = -500; $0.batteryPercent = 40 },
            row(610) { $0.houseFromSolarW = 2000; $0.inverterW = 2000; $0.batteryW = -1500; $0.batteryPercent = 42 },
            row(615) { $0.houseFromBatteryW = 300; $0.houseFromGridW = 100; $0.inverterW = 300; $0.batteryW = 320 },
        ])
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0].hour, 10 + 5.0 / 60, accuracy: 0.001)
        XCTAssertEqual(points[0].directW, 1500)
        XCTAssertEqual(points[0].chargingW, 1000)
        XCTAssertEqual(points[0].fedInW, 1000)
        XCTAssertEqual(points[0].batteryPercent, 42)
        XCTAssertEqual(points[1].houseW, 400)
        XCTAssertEqual(points[1].stackedW, 400)
    }

    func testTheLastRowOfTheDayStaysAtTheEnd() {
        let points = DayCurve.points([row(24 * 60 - 5) { $0.houseFromGridW = 1 }, row(24 * 60) { $0.houseFromGridW = 1 }])
        XCTAssertEqual(points.map(\.hour), [24 - 5.0 / 60])
    }

    func testScaleUsesRoundSteps() {
        XCTAssertEqual(DayCurve.scale(for: 3.6).top, 4)
        XCTAssertEqual(DayCurve.scale(for: 9.1).top, 10)
        XCTAssertEqual(DayCurve.scale(for: 0).top, 0.25)
    }
}
