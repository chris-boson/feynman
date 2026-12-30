import XCTest
@testable import FeynmanCore

private func day(_ text: String) -> LocalDay { LocalDay(text)! }

final class RodCloudTests: XCTestCase {
    private let answer = #"{"2026-01-01T00:00:00.000+01:00":{"i_power":{"sum":384},"i_temp1":{"mean":523,"min":521,"max":526}},"2026-01-01T00:15:00.000+01:00":{"i_power":{"sum":0}},"2026-01-01T00:30:00.000+01:00":{}}"#

    func testReadsQuarterHours() async throws {
        let answer = answer
        let asked = Asked()
        let cloud = RodCloud(serial: "1234567890123456", token: "secret") { request in
            asked.request = request
            return (Data(answer.utf8), 200)
        }
        let samples = try await cloud.samples(day("2026-01-01"), day("2026-01-02"))
        let first = Int(day("2026-01-01").start / 900)
        XCTAssertEqual(samples, [first: RodSample(wattHours: 384, waterC: 52.3), first + 1: RodSample(wattHours: 0)])
        let url = asked.request!.url!.absoluteString
        XCTAssertTrue(url.hasPrefix("https://api.my-pv.com/api/v1/device/1234567890123456/logdata?beginDate=2026-01-01&endDate=2026-01-02"))
        XCTAssertEqual(asked.request!.httpMethod, "GET")
        XCTAssertEqual(asked.request!.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
    }

    private final class Asked: @unchecked Sendable { var request: URLRequest? }

    func testExplainsWhatWentWrong() async {
        for (status, expected) in [(401, RodCloudError.wrongToken), (403, .wrongToken), (404, .wrongSerial), (429, .dailyLimit), (503, .unexpected(503))] {
            do {
                _ = try await RodCloud(serial: "1234567890123456", token: "t") { _ in (Data(), status) }.samples(day("2026-01-01"), day("2026-01-02"))
                XCTFail("Should fail")
            } catch { XCTAssertEqual(error as? RodCloudError, expected) }
        }
        do {
            _ = try await RodCloud(serial: "../x", token: "t") { _ in XCTFail("Asked"); return (Data(), 200) }.samples(day("2026-01-01"), day("2026-01-02"))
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
    private let start = Int(LocalDay("2026-01-01")!.start / 900)

    func testAddsUpEnergyAndAveragesTheWater() {
        var series = RodSeries()
        series.merge([start + 96: RodSample(wattHours: 500, waterC: 50), start + 97: RodSample(wattHours: 100, waterC: 60)])
        series.merge([start: RodSample(wattHours: 1000), start + 96: RodSample(wattHours: 700, waterC: 50)])
        let history = RodHistory(series)
        XCTAssertEqual(history.days.map(\.wattHours), [1000, 800])
        XCTAssertEqual(history.days.map(\.waterC), [nil, 55])
        XCTAssertEqual(history.months.map(\.wattHours), [1800])
        XCTAssertEqual(history.first, LocalDay("2026-01-01"))
        XCTAssertNil(history.sum(from: Double(start + 1) * 900, to: Double(start + 96) * 900).wattHours)
        XCTAssertEqual(history.sum(from: 0, to: 4e9).wattHours, 1800)
        XCTAssertNil(RodHistory().sum(from: 0, to: 4e9).wattHours)
    }

    func testShowsHoursCloseUp() {
        var series = RodSeries()
        series.merge([start: RodSample(wattHours: 10), start + 1: RodSample(wattHours: 5), start + 4: RodSample(wattHours: 20), start + 192: RodSample(wattHours: 30)])
        let day = LocalDay("2026-01-01")!
        XCTAssertEqual(RodHistory(series).bars(.hours, in: Viewport(day...day)).compactMap(\.wattHours), [15, 20])
    }
}

final class RodStoreTests: XCTestCase {
    private var directory: URL!
    override func setUp() { directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    /// Has a value on each day of 2025 and none before.
    private actor Cloud {
        private(set) var asked: [String] = []
        func samples(_ first: LocalDay, _ last: LocalDay) -> [Int: RodSample] {
            asked.append("\(first) \(last)")
            var samples: [Int: RodSample] = [:]
            var day = first
            while day <= last {
                if day.year == 2025 { samples[Int(day.start / 900)] = RodSample(wattHours: 1) }
                day = day.adding(1)
            }
            return samples
        }
    }

    func testLoadsBackwardsUntilThereIsNothingMore() async throws {
        let cloud = Cloud(), store = try RodStore(directory: directory)
        try await store.loadNew(until: day("2025-12-31")) { await cloud.samples($0, $1) }
        while !(await store.isComplete) { try await store.loadOlder { await cloud.samples($0, $1) } }
        let asked = await cloud.asked
        XCTAssertEqual(asked.first, "2025-12-02 2025-12-31")
        // Thirteen stretches reach back into 2024, and nine empty ones end the search.
        XCTAssertEqual(asked.count, 22)
        let again = try RodStore(directory: directory)
        let series = await again.series, isComplete = await again.isComplete
        XCTAssertEqual(RodHistory(series).sum(from: 0, to: 4e9).wattHours, 365)
        XCTAssertTrue(isComplete)
    }

    func testLoadsOnlyWhatIsNew() async throws {
        let cloud = Cloud(), store = try RodStore(directory: directory)
        try await store.loadNew(until: day("2025-03-01")) { await cloud.samples($0, $1) }
        try await store.loadNew(until: day("2025-03-02")) { await cloud.samples($0, $1) }
        try await store.loadNew(until: day("2025-04-15")) { await cloud.samples($0, $1) }
        let asked = await cloud.asked
        XCTAssertEqual(asked.dropFirst(), ["2025-03-01 2025-03-02", "2025-03-02 2025-03-31", "2025-04-01 2025-04-15"])
    }
}

final class HeatSourceTests: XCTestCase {
    /// Quarter hours from the given time on: temperature, and the rod's power in watts.
    private func history(_ start: String, _ samples: [(Double?, Double)]) -> RodHistory {
        var series = RodSeries()
        let first = Int((try! Date(start, strategy: .iso8601)).timeIntervalSince1970 / 900)
        series.merge(Dictionary(uniqueKeysWithValues: samples.enumerated().map { (first + $0, RodSample(wattHours: $1.1 / 4, waterC: $1.0)) }))
        return RodHistory(series)
    }

    private func sources(_ history: RodHistory) -> [HeatSource?] {
        let all = history.days[0]
        return history.water(in: Viewport(all.day...all.day)).map { $0?.source }
    }

    func testTheBurnerHeatsFast() {
        // Slow at first, then fast, then nearly level, until the heating takes the warmth.
        let history = history("2026-01-10T03:00:00Z", [(20, 0), (22, 0), (30, 0), (38, 0), (38.1, 0), (35, 0), (34, 0)])
        XCTAssertEqual(sources(history), [nil, .burner, .burner, .burner, .burner, nil, nil])
        XCTAssertEqual(history.days[0].hours, [.burner: 1])
    }

    func testTheRodIsMeasured() {
        XCTAssertEqual(sources(history("2026-06-10T09:00:00Z", [(20, 0), (28, 3000), (30, 240), (31, 160)])), [nil, .rod, .rod, .panels])
        // It also ends what looked like the burner.
        XCTAssertEqual(sources(history("2026-06-10T03:00:00Z", [(20, 0), (28, 0), (30, 3000), (32, 3000)])), [nil, .burner, .rod, .rod])
    }

    func testPanelsHeatSlowlyByDay() {
        XCTAssertEqual(sources(history("2026-06-10T09:00:00Z", [(20, 0), (20.3, 0), (21, 0), (21.2, 0)])), [nil, .panels, .panels, nil])
        XCTAssertEqual(sources(history("2026-06-10T23:00:00Z", [(20, 0), (20.3, 0)])), [nil, .unknown])
    }

    func testAGapEndsTheBurner() {
        XCTAssertEqual(sources(history("2026-01-10T03:00:00Z", [(20, 0), (28, 0), (nil, 0), (30, 0), (30.1, 0)])), [nil, .burner, nil, nil, nil])
    }

    func testStartsWithTheValuesFromTheBuild() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = Int(day("2026-01-01").start / 900), file = directory.appending(path: "seed.json")
        try Data(#"{"first":\#(first),"water":[20.5,null,21],"wattHours":[0,null,100]}"#.utf8).write(to: file)
        let store = try RodStore(directory: directory, seed: WaterSeed.load(file))
        let history = RodHistory(await store.series)
        XCTAssertEqual(history.water(at: day("2026-01-01").start)?.degrees, 20.5)
        XCTAssertNil(history.water(at: day("2026-01-01").start + 900))
        XCTAssertEqual(history.days.map(\.wattHours), [100])
        try await store.loadNew(until: day("2026-01-02")) { first, last in
            XCTAssertEqual("\(first) \(last)", "2026-01-01 2026-01-02")
            return [:]
        }
        XCTAssertEqual(WaterSeed.load(directory.appending(path: "missing.json")), [:])
    }
}
