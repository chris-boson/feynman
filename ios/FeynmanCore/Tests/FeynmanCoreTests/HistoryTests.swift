import XCTest
@testable import FeynmanCore

private func berlin(_ text: String) -> Date {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = LocalDay.calendar.timeZone
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter.date(from: text)!
}

private func day(_ text: String) -> LocalDay { LocalDay(text)! }

/// 288 rows from 00:05 to 24:00, like a real day.
private func fullDay(_ name: String, house: Double = 1000, fromGrid: Double = 0, solar: Double = 0) -> [LogRow] {
    let start = berlin("\(name) 00:00")
    return (1...288).map {
        LogRow(
            time: start.addingTimeInterval(Double($0) * 300 + 7), solarW: solar, batteryW: 0, batteryPercent: 50, houseFromBatteryW: 0,
            houseFromSolarW: house - fromGrid, houseFromGridW: fromGrid, inverterW: house - fromGrid, houseW: house
        )
    }
}

final class InverterLogTests: XCTestCase {
    func testReadsTheColumnsAndSkipsCounterRows() {
        let text = """
        Wechselrichter Logdaten\r
        akt. Zeit:\t0\r
        \r
        Zeit\tDC1 P\tDC2 P\tDC3 P\tSOC H\tHC1 P\tHC2 P\tHC3 P\tAC1 P\tAC2 P\tAC3 P\tSH1 P\ttotal E\r
        1794736215\t1277\t-\t988\t7\t1027\t1143\t8\t700\t700\t779\t2178\t-\r
        1794736300\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t-\t12345\r
        """
        XCTAssertEqual(InverterLog.parse(text), [LogRow(
            time: Date(timeIntervalSince1970: 1794736215), solarW: 1277, batteryW: 988, batteryPercent: 7, houseFromBatteryW: 1027,
            houseFromSolarW: 1143, houseFromGridW: 8, inverterW: 2179, houseW: 2178
        )])
        XCTAssertEqual(InverterLog.parse("Wechselrichter Logdaten"), [])
    }

    func testARowJustAfterMidnightBelongsToTheDayBefore() {
        let rows = ["2026-11-13 23:55", "2026-11-14 00:00", "2026-11-14 00:05"].map { LogRow(time: berlin($0), solarW: 1) }
        let days = InverterLog.byDay(rows)
        XCTAssertEqual(days[day("2026-11-13")]?.count, 2)
        XCTAssertEqual(days[day("2026-11-14")]?.count, 1)
    }

    func testAGapCountsOnlyTheRowsOwnFiveMinutes() {
        let rows = ["10:00", "10:05", "12:00"].map { LogRow(time: berlin("2026-11-14 \($0)")) }
        XCTAssertEqual(InverterLog.durations(rows), [300, 300, 300])
    }

    func testDaysAcrossTheClockChange() {
        XCTAssertEqual(day("2026-03-28").adding(2), day("2026-03-30"))
        XCTAssertEqual(LocalDay(berlin("2026-03-30 00:10")), day("2026-03-30"))
        XCTAssertEqual(day("2026-10-24").days(until: day("2026-10-26")), 2)
    }
}

final class EnergyDayTests: XCTestCase {
    private let wh = { (watts: Double) in watts / 12 }

    func testAddsUpEnergyLikeTheWebVersion() {
        let rows = [
            LogRow(time: berlin("2026-11-14 12:00"), solarW: 3000, batteryW: -1000, houseFromSolarW: 1200, inverterW: 2000, houseW: 1200),
            LogRow(time: berlin("2026-11-14 12:05"), batteryW: 500, houseFromBatteryW: 480, houseFromGridW: 300, inverterW: 480, houseW: 780),
            LogRow(time: berlin("2026-11-14 12:10"), batteryW: -1200, houseFromGridW: 200, inverterW: -1300, houseW: 200),
        ]
        let amounts = EnergyDay(day: day("2026-11-14"), rows: rows).amounts
        XCTAssertEqual(amounts.solar, wh(3000), accuracy: 0.01)
        XCTAssertEqual(amounts.house, wh(1200 + 780 + 200), accuracy: 0.01)
        XCTAssertEqual(amounts.bought, wh(300 + 200 + 1300), accuracy: 0.01)
        XCTAssertEqual(amounts.fedIn, wh(800), accuracy: 0.01)
        XCTAssertEqual(amounts.batteryIn, wh(2200), accuracy: 0.01)
        XCTAssertEqual(amounts.batteryOut, wh(500), accuracy: 0.01)
    }

    func testEstimatesTheCarOnlyAtNight() {
        func block(_ hour: String) -> [LogRow] {
            ["05", "10", "15", "20"].map { LogRow(time: berlin("2026-11-14 \(hour):\($0)"), houseFromGridW: 8650, houseW: 8650) }
        }
        XCTAssertEqual(EnergyDay(day: day("2026-11-14"), rows: block("01")).car, 4 * wh(8400), accuracy: 0.1)
        XCTAssertEqual(EnergyDay(day: day("2026-11-14"), rows: block("13")).car, 0)
    }

    func testFullDay() {
        let result = EnergyDay(day: day("2026-06-01"), rows: fullDay("2026-06-01"))
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(result.amounts.house, 24000, accuracy: 1)
        XCTAssertEqual(result.houseByHour, Array(repeating: 1000, count: 24))
    }
}

final class StatisticsTests: XCTestCase {
    private let available = day("2025-05-16")...day("2026-06-10")

    private func history(_ days: [(String, Double, Double)]) -> [LocalDay: EnergyDay] {
        Dictionary(uniqueKeysWithValues: days.map { name, house, grid in
            (day(name), EnergyDay(day: day(name), rows: fullDay(name, house: house, fromGrid: grid, solar: house)))
        })
    }

    func testPeriods() {
        let week = StatisticsPeriod(.week, around: day("2026-06-10"), available: available)
        XCTAssertEqual(week.days, day("2026-06-08")...day("2026-06-14"))
        XCTAssertEqual(StatisticsPeriod(.month, around: day("2026-03-10"), available: available).days, day("2026-03-01")...day("2026-03-31"))
        XCTAssertEqual(StatisticsPeriod(.year, around: day("2026-03-10"), available: available).days, day("2026-01-01")...day("2026-12-31"))
        XCTAssertNil(week.shifted(by: 1, available: available))
        XCTAssertEqual(week.shifted(by: -1, available: available)?.days.lowerBound, day("2026-06-01"))
        let first = StatisticsPeriod(.month, around: day("2025-05-20"), available: available)
        XCTAssertNil(first.shifted(by: -1, available: available))
    }

    func testHighlights() {
        let days = history([("2026-06-01", 1000, 0), ("2026-06-02", 2000, 0), ("2026-06-03", 500, 400), ("2026-06-04", 1000, 0)])
        let result = Statistics(StatisticsPeriod(.month, around: day("2026-06-01"), available: available), from: days)
        XCTAssertEqual(result.bestSolar?.day, day("2026-06-02"))
        XCTAssertEqual(result.lowestUse?.day, day("2026-06-03"))
        XCTAssertEqual(result.independentDays, 3)
        XCTAssertEqual(result.longestIndependentRun, 2)
        XCTAssertEqual(result.averagePerDay!.house, 27000, accuracy: 1)
        XCTAssertEqual(result.typicalHouse[3], 1125, accuracy: 1)
    }

    func testComparesOnlyMatchingDays() {
        let days = history([("2025-06-01", 1000, 0), ("2025-06-02", 1000, 0), ("2025-06-20", 5000, 0), ("2026-06-01", 1500, 0), ("2026-06-02", 1500, 0)])
        let month = Statistics(StatisticsPeriod(.month, around: day("2026-06-01"), available: available), from: days)
        XCTAssertEqual(month.comparison!.house!, 50, accuracy: 0.1)
        XCTAssertEqual(month.comparison?.days, 2)
        XCTAssertNil(month.comparison?.bought)
        XCTAssertNil(Statistics(StatisticsPeriod(.month, around: day("2025-06-01"), available: available), from: days).comparison)
    }

    func testAnyStretchIsComparedWithAYearEarlier() {
        let days = history([("2025-06-01", 1000, 0), ("2026-06-01", 1500, 0)])
        let period = StatisticsPeriod(Viewport(start: day("2026-06-01").start - 3600, end: day("2026-06-02").start + 7200))
        XCTAssertEqual(period.days, day("2026-06-01")...day("2026-06-01"))
        XCTAssertEqual(Statistics(period, from: days).comparison!.house!, 50, accuracy: 0.1)
    }

    func testAFewHoursBelongToTheirDay() {
        let noon = day("2026-06-01").start + 12 * 3600
        XCTAssertEqual(StatisticsPeriod(Viewport(start: noon, end: noon + 4 * 3600)).days, day("2026-06-01")...day("2026-06-01"))
    }
}

final class EnergyHistoryTests: XCTestCase {
    private final class Log: @unchecked Sendable {
        let first: LocalDay
        var downloads: [ClosedRange<LocalDay>] = []
        init(first: String) { self.first = day(first) }

        func fetch(_ from: LocalDay, _ to: LocalDay) -> [LogRow] {
            downloads.append(from...to)
            // The real log is cut at midnight, so the first row belongs to the day before.
            let days = sequence(first: from.adding(-1)) { $0 < to ? $0.adding(1) : nil }.filter { $0 >= self.first }
            let range = berlin("\(from) 00:00")..<berlin("\(to.adding(1)) 00:00")
            return days.flatMap { fullDay($0.description) }.filter { range.contains($0.time) }
        }
    }

    private var directory: URL!
    override func setUp() { directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func makeHistory(_ log: Log, now: String = "2026-06-10 10:00") throws -> EnergyHistory {
        try EnergyHistory(directory: directory, now: { berlin(now) }, fetch: { log.fetch($0, $1) })
    }

    func testLoadsBackToTheStartOfTheLog() async throws {
        let log = Log(first: "2026-05-20")
        let history = try makeHistory(log)
        while try await history.loadMore() {}
        let days = await history.days
        let first = await history.firstDay
        XCTAssertEqual(first, day("2026-05-20"))
        XCTAssertEqual(days.values.filter(\.isComplete).count, 21)
        XCTAssertNil(days[day("2026-06-10")])

        // A new start reads everything from the phone.
        let count = log.downloads.count
        let again = try makeHistory(log)
        let more = try await again.loadMore()
        XCTAssertFalse(more)
        XCTAssertEqual(log.downloads.count, count)
        let rows = try await again.rows(of: day("2026-05-25"))
        XCTAssertEqual(rows.count, 288)
        XCTAssertEqual(log.downloads.count, count)
    }

    func testTheTimelineIsRebuiltFromStoredDays() async throws {
        let log = Log(first: "2026-05-20")
        let history = try makeHistory(log)
        _ = try await history.loadMore()
        let before = try await history.timeline()
        XCTAssertEqual(before.days.count, 7)
        try FileManager.default.removeItem(at: directory.appending(path: "hours-1.bin"))
        let after = try await makeHistory(log).timeline()
        XCTAssertEqual(after, before)
    }

    func testKeepsDailyTotalsFromBeforeTheLog() async throws {
        let log = Log(first: "2026-05-20")
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var total = EnergyAmounts()
        total.solar = 8000
        total.houseFromGrid = 5000
        try JSONEncoder().encode(["2024-06-01": total, "2026-06-09": total]).write(to: file)
        try await makeHistory(log).importTotals(from: file)

        let history = try makeHistory(log)
        _ = try await history.loadMore()
        let days = await history.days, first = await history.firstDay
        XCTAssertEqual(first, day("2024-06-01"))
        XCTAssertEqual(days[day("2024-06-01")]!.amounts.solar, 8000)
        XCTAssertNotEqual(days[day("2026-06-09")]!.amounts.solar, 8000)
        let timeline = try await history.timeline()
        XCTAssertEqual(timeline.days.first?.day, day("2024-06-01"))
        let statistics = Statistics(StatisticsPeriod(.month, around: day("2024-06-01"), available: day("2024-06-01")...day("2026-06-10")), from: days)
        XCTAssertEqual(statistics.averagePerDay!.solar, 8000)
        XCTAssertTrue(statistics.typicalHouse.isEmpty)
        XCTAssertEqual(statistics.typicalDays, 0)
        XCTAssertNil(statistics.car)
    }

    func testTodayIsNeverKept() async throws {
        let log = Log(first: "2026-05-20")
        let history = try makeHistory(log)
        _ = try await history.rows(of: day("2026-06-10"))
        let days = await history.days
        XCTAssertNotNil(days[day("2026-06-10")])
        _ = try await history.rows(of: day("2026-06-10"))
        XCTAssertEqual(log.downloads.count, 2)
    }

    func testYesterdayWaitsForItsLastRow() async throws {
        let log = Log(first: "2026-05-20")
        let history = try makeHistory(log, now: "2026-06-10 00:10")
        _ = try await history.loadMore()
        let days = await history.days
        XCTAssertNil(days[day("2026-06-09")])
        XCTAssertNotNil(days[day("2026-06-08")])
    }

    func testAnEmptyLogIsAFault() async throws {
        let history = try makeHistory(Log(first: "2027-01-01"))
        await assertThrows(.unexpectedResponse) { _ = try await history.loadMore() }
    }

    func testTakesOverTheWebVersionsDays() async throws {
        let log = Log(first: "2026-05-20")
        let history = try makeHistory(log)
        let file = directory.appending(path: "import.json")
        let packed = ["2026-06-09": fullDay("2026-06-09").map { $0.packed + [300] }]
        try JSONEncoder().encode(packed).write(to: file)
        try await history.importDays(from: file)
        let rows = try await history.rows(of: day("2026-06-09"))
        XCTAssertEqual(rows, fullDay("2026-06-09"))
        XCTAssertTrue(log.downloads.isEmpty)
    }
}
