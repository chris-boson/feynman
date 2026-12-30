import XCTest
@testable import FeynmanCore

private final class Script: @unchecked Sendable {
    var answer = #"{"ok":true,"stored":1}"#
    private(set) var bodies: [[String: Any]] = []

    func send(_ request: URLRequest) -> (Data, Int) {
        bodies.append(try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any])
        return (Data(answer.utf8), 200)
    }

    func rows(_ kind: String) -> [[Any]] { bodies.filter { $0["kind"] as? String == kind }.flatMap { $0["rows"] as! [[Any]] } }
}

@Sendable private func rows(_ day: LocalDay) -> [LogRow]? { [LogRow(time: day.date, solarW: 1000, houseFromGridW: 500)] }

final class BackupTests: XCTestCase {
    private var directory: URL!
    override func setUp() { directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private let target = BackupTarget(address: "https://script.google.com/macros/s/x/exec", key: "secret")

    private func days(_ count: Int) -> [EnergyDay] {
        (0..<count).map { offset in
            let day = LocalDay("2026-03-01")!.adding(offset)
            return EnergyDay(day: day, rows: [LogRow(time: day.date, solarW: 1000, houseFromGridW: 500)])
        }
    }

    func testSendsEachDayOnce() async throws {
        let script = Script()
        let backup = try Backup(directory: directory, send: { script.send($0) })
        try await backup.run(days(40), to: target, rows: rows)
        XCTAssertEqual(script.rows("energy").count, 40)
        XCTAssertEqual(script.rows("energy")[0].count, 9)
        XCTAssertEqual(script.rows("days").count, 40)
        XCTAssertEqual(script.rows("days")[0][0] as? String, "2026-03-01")
        XCTAssertEqual(script.bodies[0]["key"] as? String, "secret")
        // At most a month in each request.
        XCTAssertEqual(script.bodies.count, 4)
        let last = await backup.last
        XCTAssertNotNil(last)

        let later = Script()
        try await Backup(directory: directory, send: { later.send($0) }).run(days(41), to: target, rows: rows)
        XCTAssertEqual(later.rows("energy").count, 1)
    }

    func testKeepsDaysThatWereRefused() async throws {
        let script = Script()
        script.answer = #"{"ok":false,"error":"wrong key"}"#
        let backup = try Backup(directory: directory, send: { script.send($0) })
        do {
            try await backup.run(days(1), to: target, rows: rows)
            XCTFail("accepted")
        } catch { XCTAssertEqual(error as? BackupError, .refused("wrong key")) }
        script.answer = #"{"ok":true,"stored":1}"#
        try await backup.run(days(1), to: target, rows: rows)
        XCTAssertEqual(script.rows("energy").count, 2)
    }

    func testDailyTotalsHaveNoRows() async throws {
        let script = Script()
        var total = EnergyAmounts()
        total.solar = 8000
        let day = EnergyDay(day: LocalDay("2022-06-01")!, total: total)
        try await Backup(directory: directory, send: { script.send($0) }).run([day], to: target) { _ in nil }
        XCTAssertEqual(script.bodies.count, 1)
        XCTAssertEqual(script.rows("days")[0][1] as? Double, 8000)
        XCTAssertTrue(script.rows("days")[0][6] is NSNull)
    }

    func testAnotherAddressGetsEverything() async throws {
        let script = Script()
        let backup = try Backup(directory: directory, send: { script.send($0) })
        try await backup.run(days(1), to: target, rows: rows)
        try await backup.run(days(1), to: BackupTarget(address: "https://script.google.com/macros/s/y/exec", key: "secret"), rows: rows)
        XCTAssertEqual(script.rows("energy").count, 2)
    }

    func testNeverSendsTheKeyUnencrypted() async throws {
        let script = Script()
        do {
            try await Backup(directory: directory, send: { script.send($0) })
                .run(days(1), to: BackupTarget(address: "http://example.com", key: "secret"), rows: rows)
            XCTFail("accepted")
        } catch { XCTAssertEqual(error as? BackupError, .invalidAddress) }
        XCTAssertTrue(script.bodies.isEmpty)
    }

    func testSendsTheWholeOilLogAfterEachChange() async throws {
        let script = Script()
        let backup = try Backup(directory: directory, send: { script.send($0) })
        var log = OilLog(install: "phone", revision: 3, entries: [OilEntry(id: "a", day: LocalDay("2026-01-01")!, kind: .reading, litres: 12.5, note: "x")])
        try await backup.run(OilLog(), to: target)
        try await backup.run(log, to: target)
        try await backup.run(log, to: target)
        XCTAssertEqual(script.bodies.count, 1)
        XCTAssertEqual(script.bodies[0]["revision"] as? Int, 3)
        XCTAssertEqual(script.bodies[0]["install"] as? String, "phone")
        let row = script.rows("oil")[0]
        XCTAssertEqual(row[0] as? String, "a")
        XCTAssertEqual(row[1] as? String, "2026-01-01")
        XCTAssertEqual(row[2] as? String, "reading")
        XCTAssertEqual(row[3] as? Double, 12.5)
        XCTAssertEqual(row[4] as? String, "x")
        log.save(OilEntry(day: LocalDay("2026-02-01")!, kind: .delivery, litres: 1000))
        try await backup.run(log, to: target)
        XCTAssertEqual(script.rows("oil").count, 3)
        // The energy days are counted on their own.
        try await backup.run(days(1), to: target, rows: rows)
        XCTAssertNil(script.bodies.last!["revision"])
    }
}
