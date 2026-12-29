import XCTest
@testable import FeynmanCore

final class BlindMoveTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 0)
    private let up = BlindState(height: 0, slatAngle: -75)

    private func progress(_ reported: BlindState?, after seconds: Double, before: BlindState?) -> BlindMove.Progress {
        var move = BlindMove(target: BlindTarget(height: 100, slatAngle: 0), before: before, at: start)
        if let reported { move.report(reported) }
        return move.progress(at: start.addingTimeInterval(seconds))
    }

    func testABlindThatKeepsItsPositionDidNotStart() {
        XCTAssertEqual(progress(up, after: 10, before: up), .moving)
        XCTAssertEqual(progress(up, after: 21, before: up), .notStarted)
    }

    func testABlindOnItsWayGetsTwoMinutes() {
        let halfway = BlindState(height: 50, slatAngle: 75)
        XCTAssertEqual(progress(halfway, after: 60, before: up), .moving)
        XCTAssertEqual(progress(halfway, after: 121, before: up), .stoppedElsewhere)
        XCTAssertEqual(progress(BlindState(height: 99, slatAngle: 3), after: 60, before: up), .arrived)
    }

    func testABlindThatIsNeverHeardOf() {
        XCTAssertEqual(progress(nil, after: 30, before: up), .moving)
        XCTAssertEqual(progress(nil, after: 41, before: up), .noAnswer)
        XCTAssertEqual(progress(up, after: 60, before: nil), .moving)
    }

    func testALateStartIsNoticed() {
        var move = BlindMove(target: BlindTarget(height: 100), before: up, at: start)
        move.report(up)
        XCTAssertEqual(move.progress(at: start.addingTimeInterval(30)), .notStarted)
        XCTAssertTrue(move.isWorthWatching(at: start.addingTimeInterval(30)))
        move.report(BlindState(height: 20, slatAngle: 75))
        XCTAssertEqual(move.progress(at: start.addingTimeInterval(35)), .moving)
        XCTAssertFalse(move.isWorthWatching(at: start.addingTimeInterval(121)))
    }
}
