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

    private func boiler(_ hours: Double?, _ starts: Double?) -> BoilerState {
        var state = BoilerState()
        state.burnerHours = hours
        state.burnerStarts = starts
        return state
    }

    func testKeepsOneBoilerRowAnHour() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000), file = directory.appending(path: "boiler.json")
        XCTAssertNil(try BoilerLog.load(file))
        var log = BoilerLog()
        XCTAssertFalse(log.add(boiler(nil, nil), at: start))
        XCTAssertTrue(log.add(boiler(10, 5), at: start))
        XCTAssertFalse(log.add(boiler(11, 6), at: start + 3599))
        XCTAssertTrue(log.add(boiler(11, nil), at: start + 3600))
        try log.save(file)
        XCTAssertEqual(try BoilerLog.load(file), log)
        try Data("x".utf8).write(to: file)
        XCTAssertThrowsError(try BoilerLog.load(file))
    }

    func testSendsEachBoilerRowOnce() async throws {
        let script = Script()
        let backup = try Backup(directory: directory, send: { script.send($0) })
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var log = BoilerLog()
        try await backup.run(log, to: target)
        XCTAssertTrue(script.bodies.isEmpty)
        _ = log.add(boiler(10.5, 5), at: start)
        try await backup.run(log, to: target)
        try await backup.run(log, to: target)
        _ = log.add(boiler(11, nil), at: start + 7200)
        try await backup.run(log, to: target)
        let rows = script.rows("boiler")
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0][0] as? Double, 1_800_000_000_000)
        XCTAssertEqual(rows[0][1] as? Double, 10.5)
        XCTAssertEqual(rows[0][2] as? Double, 5)
        XCTAssertTrue(rows[0][3] is NSNull)
        XCTAssertTrue(rows[1][2] is NSNull)
    }

    func testSendsTheRodsValuesOncePerSet() async throws {
        let script = Script()
        let backup = try Backup(directory: directory, send: { script.send($0) })
        var rod = RodSeries()
        try await backup.run(rod, to: target)
        XCTAssertTrue(script.bodies.isEmpty)
        rod.merge(Dictionary(uniqueKeysWithValues: (0..<3000).map { (2_000_000 + $0, RodSample(wattHours: 12.3, waterC: $0 == 0 ? nil : 52.3)) }))
        try await backup.run(rod, to: target)
        try await backup.run(rod, to: target)
        XCTAssertEqual(script.bodies.count, 2)
        let rows = script.rows("rod")
        XCTAssertEqual(rows.count, 3000)
        XCTAssertEqual(rows[1].map { $0 as? Double }, [1_800_000_900_000, 12.3, 52.3])
        XCTAssertTrue(rows[0][2] is NSNull)
        rod.merge([2_003_005: RodSample(wattHours: 1)])
        try await backup.run(rod, to: target)
        XCTAssertEqual(script.rows("rod").count, 6001)
    }

    private func weather(_ slot: Int, _ wind: Double?) -> WeatherSample {
        WeatherSample(time: Double(slot * AirSeries.step), wind: wind, light: 20.126, temperature: nil, isRaining: false)
    }

    func testSendsEachFinishedQuarterOfTheWeatherOnce() async throws {
        let script = Script()
        let backup = try Backup(directory: directory, send: { script.send($0) })
        try await backup.run(weather: AirSeries(), to: target)
        var series = AirSeries()
        // The gap in between has nothing to send.
        series.merge(WeatherSample.quarters([weather(2_000_000, 3.5), weather(2_000_004, nil), weather(2_000_005, 1)]))
        try await backup.run(weather: series, to: target)
        try await backup.run(weather: series, to: target)
        XCTAssertEqual(script.bodies.count, 1)
        let rows = script.rows("weather")
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0][0] as? Double, 1_800_000_000_000)
        XCTAssertEqual(rows[0][1] as? Double, 3.5)
        XCTAssertEqual(rows[0][2] as? Double, 20.13)
        XCTAssertTrue(rows[0][3] is NSNull)
        XCTAssertEqual(rows[0][4] as? Double, 0)
        XCTAssertTrue(rows[1][1] is NSNull)
        series.merge(WeatherSample.quarters([weather(2_000_005, 7), weather(2_000_006, 2)]))
        try await backup.run(weather: series, to: target)
        XCTAssertEqual(script.rows("weather").count, 3)
        XCTAssertEqual(script.rows("weather")[2][1] as? Double, 7)
    }

    func testSendsTheDataUseWithoutHardwareAddresses() async throws {
        let script = Script()
        let backup = try Backup(directory: directory, send: { script.send($0) })
        func report(_ bytes: Double) -> RouterReport {
            RouterReport(used: bytes * 2, devices: [.init(names: ["tv", "radio"], received: bytes, sent: 0, key: "AABBCCDDEEFF", id: 0)])
        }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var log = UsageLog()
        try await backup.run(log, to: target)
        XCTAssertTrue(script.bodies.isEmpty)
        _ = log.add(report(100), at: start)
        try await backup.run(log, to: target)
        try await backup.run(log, to: target)
        _ = log.add(report(150), at: start + 7200)
        try await backup.run(log, to: target)
        XCTAssertEqual(script.bodies.count, 2)
        let rows = script.rows("usage")
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows[0][0] as? Double, 1_800_000_000_000)
        XCTAssertEqual(rows[0][1] as? String, "total")
        XCTAssertEqual(rows[0][2] as? Double, 200)
        XCTAssertEqual(rows[1][2] as? Double, 100)
        XCTAssertEqual(rows[1][3] as? String, "tv + radio")
        let device = try XCTUnwrap(rows[1][1] as? String)
        XCTAssertEqual(device.count, 8)
        XCTAssertFalse("AABBCCDDEEFF".contains(device.uppercased()))
        XCTAssertEqual(rows[3][1] as? String, device)
    }
}
