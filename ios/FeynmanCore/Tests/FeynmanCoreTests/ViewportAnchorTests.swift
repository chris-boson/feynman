import XCTest
@testable import FeynmanCore

final class ViewportAnchorTests: XCTestCase {
    private func day(_ text: String) -> LocalDay { LocalDay(text)! }

    private func anchor(_ first: String, _ last: String, now: String) -> LocalDay {
        LocalDay(seconds: Viewport(day(first)...day(last)).latest(now: day(now).start + 3600))
    }

    func testAnotherSpanStartsFromTheEndOfTheOneShown() {
        XCTAssertEqual(anchor("2025-01-01", "2025-12-31", now: "2027-01-01"), day("2025-12-31"))
        XCTAssertEqual(anchor("2026-02-01", "2026-02-28", now: "2027-01-01"), day("2026-02-28"))
    }

    func testAPeriodThatIsNotOverEndsToday() {
        XCTAssertEqual(anchor("2027-01-01", "2027-12-31", now: "2027-03-10"), day("2027-03-10"))
    }
}
