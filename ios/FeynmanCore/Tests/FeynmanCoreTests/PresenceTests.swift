import XCTest
@testable import FeynmanCore

final class PresenceTests: XCTestCase {
    /// A made-up house that quietly uses 100 to 110 W, with strong sun around noon.
    private func day(_ extra: [Int: Double] = [:], car: [Int: Double] = [:], hours: Int = 24, scale: Double = 1) -> [Presence.Hour] {
        (0..<hours).map { hour in
            .init(houseW: scale * (100 + 10 * Double(hour % 2) + (extra[hour] ?? 0)), solarW: (10...15).contains(hour) ? 2000 * scale : 0, carWh: car[hour] ?? 0)
        }
    }

    private func days(scale: Double = 1) -> [[Presence.Hour]] {
        var days = Array(repeating: day(scale: scale), count: 60)
        days[20] = day([7: 300, 18: 500, 19: 600, 20: 400], scale: scale)
        days[21] = day(car: [1: 3000], scale: scale)
        days[22] = day([18: 250, 19: 200, 20: 150], scale: scale)
        // Only in strong sun.
        days[23] = day([12: 1500, 13: 1500, 14: 1500], scale: scale)
        days[24] = []
        days[25] = day(hours: 15, scale: scale)
        days[26] = day([6: 500, 7: 500, 8: 500], hours: 12, scale: scale)
        // A single short peak.
        days[27] = day([3: 600], scale: scale)
        days[59] = day([18: 500, 19: 600, 20: 400], scale: scale)
        return days
    }

    func testBusyHoursMeanThatSomeoneIsHome() {
        let home: Set = [20, 21, 26, 59], unsure: Set = [22, 24, 25, 27]
        for scale in [1.0, 4] {
            for (index, answer) in Presence.answers(days(scale: scale)).enumerated() {
                XCTAssertEqual(answer, unsure.contains(index) ? nil : home.contains(index), "\(index)")
            }
        }
    }

    func testNeedsTwoWeeks() {
        XCTAssertEqual(Presence.answers(Array(repeating: day(), count: 13)), Array(repeating: nil, count: 13))
    }
}
