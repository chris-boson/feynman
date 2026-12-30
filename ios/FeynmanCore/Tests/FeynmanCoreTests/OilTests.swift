import XCTest
@testable import FeynmanCore

private func day(_ text: String) -> LocalDay { LocalDay(text)! }
private func reading(_ name: String, _ litres: Double, id: String? = nil) -> OilEntry { OilEntry(id: id ?? name, day: day(name), kind: .reading, litres: litres) }

final class OilHistoryTests: XCTestCase {
    func testSpreadsUseEvenlyBetweenReadings() {
        let history = OilHistory([reading("2026-01-01", 100), reading("2026-01-11", 200), reading("2026-02-10", 260)])
        XCTAssertEqual(history.used(from: day("2026-01-01").start, to: day("2026-01-06").start)!, 50, accuracy: 0.001)
        XCTAssertEqual(history.used(from: day("2026-01-06").start, to: day("2026-01-21").start)!, 70, accuracy: 0.001)
        XCTAssertEqual(history.days.count, 40)
        XCTAssertEqual(history.months.map(\.litres).reduce(0, +), 160, accuracy: 0.001)
        XCTAssertEqual(history.months.map(\.day), [day("2026-01-01"), day("2026-02-01")])
        XCTAssertEqual(history.weeks.first!.day, day("2025-12-29"))
    }

    func testKnowsNothingBeyondTheReadings() {
        let history = OilHistory([reading("2026-01-01", 100), reading("2026-01-11", 200)])
        XCTAssertNil(history.used(from: day("2026-01-11").start, to: day("2026-02-01").start))
        XCTAssertNil(history.used(from: day("2025-01-11").start, to: day("2026-01-01").start))
        XCTAssertEqual(history.used(from: day("2025-01-01").start, to: day("2027-01-01").start), 100)
        XCTAssertEqual(OilHistory().years, [])
        XCTAssertNil(OilHistory([reading("2026-01-01", 100)]).used(from: 0, to: 4e9))
    }

    func testHeatingYearsRunFromJulyToJune() {
        let history = OilHistory([reading("2023-07-01", 0), reading("2024-07-01", 1000), reading("2025-07-01", 1800), reading("2025-12-31", 2300)])
        XCTAssertEqual(history.years.map(\.name), ["23/24", "24/25", "25/26"])
        XCTAssertEqual(history.years.map(\.litres), [1000, 800, 500])
        XCTAssertEqual(history.years.map(\.isComplete), [true, true, false])
        let (now, before) = history.thisYear!
        XCTAssertEqual(now.litres, 500)
        XCTAssertEqual(before!, 800 * 183.0 / 365, accuracy: 0.5)
    }

    func testTankFollowsUseAndDeliveries() {
        var entries = [reading("2026-01-01", 1000), reading("2026-03-01", 1500)]
        XCTAssertNil(OilHistory(entries).level)
        entries.append(OilEntry(day: day("2026-01-01"), kind: .level, litres: 2000))
        XCTAssertEqual(OilHistory(entries).level, 1500)
        entries.append(OilEntry(day: day("2026-02-01"), kind: .delivery, litres: 1200))
        XCTAssertEqual(OilHistory(entries).level, 2700)
        // A later measurement knows better.
        entries.append(OilEntry(day: day("2026-03-01"), kind: .level, litres: 2600))
        XCTAssertEqual(OilHistory(entries).level, 2600)
    }

    func testATypingErrorDoesNotCountBackwards() {
        let history = OilHistory([reading("2026-01-01", 100), reading("2026-01-02", 20), reading("2026-01-03", 130)])
        XCTAssertEqual(history.days.map(\.litres), [0, 30])
    }
}

final class OilLogTests: XCTestCase {
    func testFormatsLitres() {
        XCTAssertEqual(Format.litres(1106.9), "1,107 l")
        XCTAssertEqual(Format.litres(nil), "–")
    }

    func testKeepsTheOrderAndCountsChanges() {
        var log = OilLog(entries: [reading("2026-02-01", 200), reading("2026-01-01", 100)])
        XCTAssertEqual(log.entries.map(\.id), ["2026-01-01", "2026-02-01"])
        log.save(reading("2026-01-15", 150))
        log.save(reading("2026-03-01", 160, id: "2026-01-15"))
        XCTAssertEqual(log.entries.map(\.litres), [100, 200, 160])
        log.delete("2026-01-15")
        log.delete("unknown")
        XCTAssertEqual(log.entries.count, 2)
        XCTAssertEqual(log.revision, 3)
    }

    func testFindsTheReadingThatContradicts() {
        let log = OilLog(entries: [reading("2026-01-01", 100), reading("2026-02-01", 200), OilEntry(day: day("2026-02-02"), kind: .delivery, litres: 3000)])
        XCTAssertEqual(log.contradiction(to: reading("2026-03-01", 150))?.id, "2026-02-01")
        XCTAssertEqual(log.contradiction(to: reading("2026-01-15", 250))?.id, "2026-02-01")
        XCTAssertNil(log.contradiction(to: reading("2026-01-15", 150)))
        XCTAssertNil(log.contradiction(to: reading("2026-03-01", 150, id: "2026-02-01")))
        XCTAssertNil(log.contradiction(to: OilEntry(day: day("2026-03-01"), kind: .delivery, litres: 10)))
    }

    func testAnUnreadableFileIsNotTakenForAnEmptyOne() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/oil.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let file = OilFile(url)
        XCTAssertNil(try file.load())
        let log = OilLog(revision: 4, entries: [reading("2026-01-01", 100)])
        try file.save(log)
        XCTAssertEqual(try file.load(), log)
        try Data("{".utf8).write(to: url)
        XCTAssertThrowsError(try file.load())
    }

    func testReadsTheBundledForm() throws {
        let json = #"{"revision":1,"entries":[{"id":"sheet-2","day":"2026-01-01","kind":"reading","litres":12.5,"note":"a"}]}"#
        XCTAssertEqual(try JSONDecoder().decode(OilLog.self, from: Data(json.utf8)).entries, [OilEntry(id: "sheet-2", day: day("2026-01-01"), kind: .reading, litres: 12.5, note: "a")])
    }
}
