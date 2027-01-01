import XCTest
@testable import FeynmanCore

final class BlindReadsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let ids = [1, 2, 3]

    private func after(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    func testOneThatDoesNotAnswerDoesNotHoldUpTheOthers() {
        var reads = BlindReads()
        XCTAssertEqual(reads.next(of: ids, at: start), 1)
        reads.missed(1, at: start)
        XCTAssertEqual(reads.next(of: ids, at: after(1)), 2)
        reads.answered(2, at: after(1))
        XCTAssertEqual(reads.next(of: ids, at: after(1.5)), 3)
        reads.answered(3, at: after(1.5))
        XCTAssertNil(reads.next(of: ids, at: after(1.9)))
        XCTAssertEqual(reads.next(of: ids, at: after(2)), 1)
    }

    func testOneThatNeverAnsweredComesLastAfterARestart() {
        var reads = BlindReads(answered: [1: .distantPast, 2: after(-3600), 3: after(-7200)])
        XCTAssertEqual(reads.next(of: ids, at: start), 3)
        reads.answered(3, at: start)
        XCTAssertEqual(reads.next(of: ids, at: start), 2)
        reads.answered(2, at: start)
        XCTAssertEqual(reads.next(of: ids, at: start), 1)
        reads.missed(1, at: start)
        XCTAssertEqual(reads.next(of: ids, at: after(2)), 1)
    }

    func testPausesGrowSoThatTheRadioStaysFree() {
        var reads = BlindReads()
        var now = start
        var count = 0
        while now < after(60) {
            if reads.next(of: [1], at: now) != nil {
                reads.missed(1, at: now)
                count += 1
            }
            now.addTimeInterval(0.5)
        }
        XCTAssertEqual(count, 5)
    }

    func testReadsAgainAMinuteAfterAnAnswer() {
        var reads = BlindReads()
        reads.missed(1, at: start)
        reads.answered(1, at: start)
        XCTAssertNil(reads.next(of: [1], at: after(59)))
        XCTAssertEqual(reads.next(of: [1], at: after(60)), 1)
    }

    func testSaysThatOneIsMissingOnlyAfterSeveralTries() {
        var reads = BlindReads()
        for _ in 1...3 { reads.missed(1, at: start) }
        XCTAssertFalse(reads.isMissing(1))
        reads.missed(1, at: start)
        XCTAssertTrue(reads.isMissing(1))
        reads.answered(1, at: start)
        XCTAssertFalse(reads.isMissing(1))
    }

    func testKeepsTheLastPositions() throws {
        let suite = "blinds-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SharedStore(defaults: defaults)
        XCTAssertNil(store.lastBlinds)

        let front = Blind(id: 7, name: "Front", room: nil, slats: .init(actionId: 6, minAngle: -75, maxAngle: 75), driveActionId: 0, stopActionId: 2)
        let known = KnownBlinds(host: "hub", blinds: [
            .init(blind: front, state: BlindState(height: 60, slatAngle: -30), readAt: start),
            .init(blind: front, state: nil, readAt: .distantPast),
        ])
        store.lastBlinds = known
        XCTAssertEqual(store.lastBlinds, known)
    }
}
