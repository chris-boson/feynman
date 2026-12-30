import XCTest
@testable import FeynmanCore

private func day(_ text: String) -> LocalDay { LocalDay(text)! }

final class RodCloudTests: XCTestCase {
    private let answer = #"{"2026-01-01T00:00:00.000+01:00":{"i_power":{"sum":384},"i_temp1":{"mean":523,"min":521,"max":526}},"2026-01-01T01:00:00.000+01:00":{"i_power":{"sum":0}},"2026-01-01T02:00:00.000+01:00":{}}"#

    func testReadsHours() async throws {
        let answer = answer
        let asked = Asked()
        let cloud = RodCloud(serial: "1234567890123456", token: "secret") { request in
            asked.request = request
            return (Data(answer.utf8), 200)
        }
        let hours = try await cloud.hours(day("2026-01-01"), day("2026-01-02"))
        let first = Int(day("2026-01-01").start / 3600)
        XCTAssertEqual(hours, [first: RodHour(wattHours: 384, waterC: 52.3), first + 1: RodHour(wattHours: 0)])
        let url = asked.request!.url!.absoluteString
        XCTAssertTrue(url.hasPrefix("https://api.my-pv.com/api/v1/device/1234567890123456/logdata?beginDate=2026-01-01&endDate=2026-01-02"))
        XCTAssertEqual(asked.request!.httpMethod, "GET")
        XCTAssertEqual(asked.request!.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
    }

    private final class Asked: @unchecked Sendable { var request: URLRequest? }

    func testExplainsWhatWentWrong() async {
        for (status, expected) in [(401, RodCloudError.wrongToken), (403, .wrongToken), (404, .wrongSerial), (429, .dailyLimit), (503, .unexpected(503))] {
            do {
                _ = try await RodCloud(serial: "1234567890123456", token: "t") { _ in (Data(), status) }.hours(day("2026-01-01"), day("2026-01-02"))
                XCTFail("Should fail")
            } catch { XCTAssertEqual(error as? RodCloudError, expected) }
        }
        do {
            _ = try await RodCloud(serial: "../x", token: "t") { _ in XCTFail("Asked"); return (Data(), 200) }.hours(day("2026-01-01"), day("2026-01-02"))
            XCTFail("Should fail")
        } catch { XCTAssertEqual(error as? RodCloudError, .wrongSerial) }
    }

    func testAnEmptyStretchIsNoError() throws {
        XCTAssertEqual(try RodCloud.parse(Data("[]".utf8)), [:])
        XCTAssertEqual(try RodCloud.parse(Data("{}".utf8)), [:])
        XCTAssertThrowsError(try RodCloud.parse(Data(#"{"error":"x"}"#.utf8)))
    }
}

final class RodHistoryTests: XCTestCase {
    private let start = Int(LocalDay("2026-01-01")!.start / 3600)

    func testAddsUpEnergyAndAveragesTheWater() {
        var series = RodSeries()
        series.merge([start + 24: RodHour(wattHours: 500, waterC: 50), start + 25: RodHour(wattHours: 100, waterC: 60)])
        series.merge([start: RodHour(wattHours: 1000), start + 24: RodHour(wattHours: 700, waterC: 50)])
        let history = RodHistory(series)
        XCTAssertEqual(history.days.map(\.wattHours), [1000, 800])
        XCTAssertEqual(history.days.map(\.waterC), [nil, 55])
        XCTAssertEqual(history.months.map(\.wattHours), [1800])
        XCTAssertEqual(history.first, LocalDay("2026-01-01"))
        XCTAssertNil(history.sum(from: Double(start + 1) * 3600, to: Double(start + 24) * 3600).wattHours)
        XCTAssertEqual(history.sum(from: 0, to: 4e9).wattHours, 1800)
        XCTAssertNil(RodHistory().sum(from: 0, to: 4e9).wattHours)
    }

    func testShowsHoursCloseUp() {
        var series = RodSeries()
        series.merge([start: RodHour(wattHours: 10), start + 1: RodHour(wattHours: 20), start + 48: RodHour(wattHours: 30)])
        let day = LocalDay("2026-01-01")!
        XCTAssertEqual(RodHistory(series).bars(.hours, in: Viewport(day...day)).compactMap(\.wattHours), [10, 20])
    }
}

final class RodStoreTests: XCTestCase {
    private var directory: URL!
    override func setUp() { directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    /// Has an hour on each day of 2025 and none before.
    private actor Cloud {
        private(set) var asked: [String] = []
        func hours(_ first: LocalDay, _ last: LocalDay) -> [Int: RodHour] {
            asked.append("\(first) \(last)")
            var hours: [Int: RodHour] = [:]
            var day = first
            while day <= last {
                if day.year == 2025 { hours[Int(day.start / 3600)] = RodHour(wattHours: 1) }
                day = day.adding(1)
            }
            return hours
        }
    }

    func testLoadsBackwardsUntilThereIsNothingMore() async throws {
        let cloud = Cloud(), store = try RodStore(directory: directory)
        try await store.loadNew(until: day("2025-12-31")) { await cloud.hours($0, $1) }
        while !(await store.isComplete) { try await store.loadOlder { await cloud.hours($0, $1) } }
        let asked = await cloud.asked
        XCTAssertEqual(asked.first, "2025-09-03 2025-12-31")
        // Four stretches reach back into 2024, and three empty ones end the search.
        XCTAssertEqual(asked.count, 7)
        let again = try RodStore(directory: directory)
        let series = await again.series, isComplete = await again.isComplete
        XCTAssertEqual(RodHistory(series).sum(from: 0, to: 4e9).wattHours, 365)
        XCTAssertTrue(isComplete)
    }

    func testLoadsOnlyWhatIsNew() async throws {
        let cloud = Cloud(), store = try RodStore(directory: directory)
        try await store.loadNew(until: day("2025-03-01")) { await cloud.hours($0, $1) }
        try await store.loadNew(until: day("2025-03-02")) { await cloud.hours($0, $1) }
        try await store.loadNew(until: day("2025-08-01")) { await cloud.hours($0, $1) }
        let asked = await cloud.asked
        XCTAssertEqual(asked.dropFirst(), ["2025-03-01 2025-03-02", "2025-03-02 2025-06-29", "2025-06-30 2025-08-01"])
    }
}
