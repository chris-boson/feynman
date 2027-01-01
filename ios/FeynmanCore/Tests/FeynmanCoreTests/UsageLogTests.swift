import XCTest
@testable import FeynmanCore

final class UsageLogTests: XCTestCase {
    private func report(_ used: Double?, _ devices: [String: Double]? = nil) -> RouterReport {
        RouterReport(used: used, devices: devices?.sorted { $0.key < $1.key }.enumerated().map {
            .init(names: [$1.key.lowercased()], received: $1.value, sent: 0, key: $1.key, id: $0)
        })
    }

    private func date(_ hours: Double) -> Date { Date(timeIntervalSince1970: hours * 3600) }

    func testAddsUpWhatWasUsedSinceTheFirstReading() {
        var log = UsageLog()
        XCTAssertTrue(log.add(report(1000, ["A": 100]), at: date(0)))
        XCTAssertTrue(log.add(report(1500, ["A": 150, "B": 30]), at: date(5)))
        XCTAssertTrue(log.add(report(1600, ["B": 50]), at: date(9)))
        XCTAssertEqual(log.curve().map(\.bytes), [0, 500, 600])
        XCTAssertEqual(log.curve(of: "A").map(\.bytes), [0, 50])
        // What it had used before it was first seen is unknown.
        XCTAssertEqual(log.curve(of: "B").map(\.time), [date(5), date(9)])
        XCTAssertEqual(log.curve(of: "B").map(\.bytes), [0, 20])
        XCTAssertEqual(log.names["A"], ["a"])
    }

    func testGoesOnAfterTheRouterStartedAgainFromZero() {
        var log = UsageLog()
        for (hour, used) in [(0.0, 1000.0), (2, 1400), (4, 50), (6, 80)] { _ = log.add(report(used), at: date(hour)) }
        XCTAssertEqual(log.curve().map(\.bytes), [0, 400, 450, 480])
    }

    func testKeepsOneReadingAnHourAndTheLatest() {
        var log = UsageLog()
        for (hour, used) in [(0.0, 10.0), (0.2, 20), (0.5, 30), (1.1, 40)] { _ = log.add(report(used), at: date(hour)) }
        XCTAssertEqual(log.curve().map(\.bytes), [0, 20, 30])
        XCTAssertEqual(log.curve().map(\.time), [date(0), date(0.5), date(1.1)])
        // A restart in between must not get lost.
        _ = log.add(report(5), at: date(1.2))
        XCTAssertEqual(log.curve().last?.bytes, 35)
    }

    func testIgnoresReadingsWithoutCounters() {
        var log = UsageLog()
        XCTAssertFalse(log.add(report(nil), at: date(0)))
        XCTAssertTrue(log.curve().isEmpty)
    }

    func testSavesAndLoads() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "usage-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(try UsageLog.load(file))
        var log = UsageLog()
        _ = log.add(report(1000, ["A": 100]), at: date(0))
        try log.save(file)
        XCTAssertEqual(try UsageLog.load(file), log)
        try Data("broken".utf8).write(to: file)
        XCTAssertThrowsError(try UsageLog.load(file))
    }
}
