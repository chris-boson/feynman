import XCTest
@testable import FeynmanCore

private let noon = LocalDay("2026-06-10")!.start + 12 * 3600

private func answer(from: Double, to: Double, co2: Double = 800) -> String {
    let points = stride(from: (from / 900).rounded(.up) * 900, to: to, by: 900).map { time in
        let date = Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(Date(timeIntervalSince1970: time))
        return #"{"timestamp":"\#(date)","score":90,"sensors":[{"comp":"co2","value":\#(co2)},{"comp":"temp","value":21.5},{"comp":"lux","value":9}],"indices":[]}"#
    }
    return #"{"data":[\#(points.joined(separator: ","))]}"#
}

private let devices = #"""
{"devices":[{"name":"x","deviceType":"awair-element","deviceId":99},{"name":"y","deviceType":"awair-element","deviceId":1234}]}
"""#

/// Awair's cloud with a monitor that was set up at a given time.
private final class Cloud: @unchecked Sendable {
    let first: Double
    let quota: Int
    private(set) var requests: [URLRequest] = []
    let refusesOld: Bool
    init(first: Double, quota: Int = 100, refusesOld: Bool = false) {
        self.first = first
        self.quota = quota
        self.refusesOld = refusesOld
    }

    func send(_ request: URLRequest) -> (Data, Int) {
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer secret" else { return (Data(), 401) }
        if request.url!.path.hasSuffix("/users/self/devices") { return (Data(devices.utf8), 200) }
        requests.append(request)
        if requests.count > quota { return (Data(), 429) }
        let query = Dictionary(uniqueKeysWithValues: URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
        func time(_ name: String) -> Double { try! Date(query[name]!, strategy: .iso8601).timeIntervalSince1970 }
        if refusesOld, time("from") < first { return (Data(), 400) }
        return (Data(answer(from: max(first, time("from")), to: time("to")).utf8), 200)
    }
}

final class AwairCloudTests: XCTestCase {
    func testReadsAverages() async throws {
        let cloud = Cloud(first: 0)
        let client = AwairCloud(token: "secret") { cloud.send($0) }
        let monitor = try await client.monitors()[1]
        let samples = try await client.averages(of: monitor, from: noon - 3600, to: noon)
        XCTAssertEqual(samples.count, 4)
        XCTAssertEqual(samples[0].time, noon - 3600)
        XCTAssertEqual(samples[0].values[AirMetric.co2.rawValue], 800)
        XCTAssertEqual(samples[0].values[AirMetric.score.rawValue], 90)
        XCTAssertTrue(samples[0].values[AirMetric.voc.rawValue].isNaN)
        let url = cloud.requests[0].url!
        XCTAssertEqual(url.host, "developer-apis.awair.is")
        XCTAssertEqual(url.path, "/v1/users/self/devices/awair-element/1234/air-data/15-min-avg")
    }

    func testReadsTheLatestValuesOfAMonitorElsewhere() async throws {
        let client = AwairCloud(token: "secret") { request in
            XCTAssertTrue(request.url!.path.hasSuffix("/awair-element/1234/air-data/latest"))
            return (Data(answer(from: noon, to: noon + 1).utf8), 200)
        }
        let monitor = try JSONDecoder().decode(AwairCloud.Monitor.self, from: Data(#"{"name":"Office","deviceType":"awair-element","deviceId":1234}"#.utf8))
        XCTAssertEqual(monitor.id, "awair-element_1234")
        XCTAssertEqual(monitor.label, "Office")
        let latest = try await client.latest(of: monitor)
        XCTAssertEqual(latest?.at, Date(timeIntervalSince1970: noon))
        XCTAssertEqual(latest?.state, AirReading(score: 90, temperatureC: 21.5, co2ppm: 800))
    }

    func testReportsAWrongToken() async {
        let cloud = Cloud(first: 0)
        do {
            _ = try await AwairCloud(token: "wrong") { cloud.send($0) }.monitors()
            XCTFail("accepted")
        } catch { XCTAssertEqual(error as? AwairCloudError, .wrongToken) }
    }
}

final class AirSeriesTests: XCTestCase {
    private func series(_ hours: Int) -> AirSeries {
        var series = AirSeries()
        series.merge((0..<hours * 4).map { slot in
            var values = AirSample.noValues
            values[AirMetric.co2.rawValue] = slot % 4 == 0 ? 600 : 800
            return AirSample(time: noon + Double(slot) * 900, values: values)
        })
        return series
    }

    func testAveragesHoursAndKeepsTheRange() {
        let history = AirLevels(series(48))
        let points = history.points(.co2, in: Viewport(start: noon, end: noon + 6 * 86400))
        let first = points.first { $0.mean != nil }!
        XCTAssertEqual(first.mean!, 750, accuracy: 0.1)
        XCTAssertEqual(first.low, 600)
        XCTAssertEqual(first.high, 800)
        XCTAssertNil(history.points(.voc, in: Viewport(start: noon, end: noon + 86400)).first { $0.mean != nil })
    }

    func testNeverDrawsMoreThanFits() {
        let history = AirLevels(series(24))
        for days in [0.2, 1, 4, 16, 100, 400, 2000] {
            XCTAssertLessThan(history.points(.co2, in: Viewport(start: noon - days * 86400, end: noon)).count, 420)
        }
    }

    func testSummarizesWhatIsVisible() {
        let summary = AirLevels(series(4)).summary(.co2, in: Viewport(start: noon, end: noon + 4 * 3600))!
        XCTAssertEqual(summary.mean, 750, accuracy: 0.1)
        XCTAssertEqual(summary.low, 600)
        XCTAssertEqual(summary.high, 800)
        XCTAssertEqual(summary.goodShare, 1)
    }

    func testSurvivesTheFile() {
        let series = series(3)
        XCTAssertEqual(AirSeries(data: series.data)?.slots.count, 12)
        XCTAssertNil(AirSeries(data: Data([1, 2, 3])))
    }
}

final class AirHistoryTests: XCTestCase {
    private var directory: URL!
    override func setUp() { directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func history(_ cloud: Cloud, monitor: String = "awair-element_1234", now: Double = noon) throws -> AirHistory {
        try AirHistory(directory: directory, monitor: monitor, now: { Date(timeIntervalSince1970: now) }, send: { cloud.send($0) })
    }

    func testLoadsBackToTheFirstValueAndContinuesLater() async throws {
        let first = noon - 30 * 86400
        let cloud = Cloud(first: first)
        let history = try history(cloud)
        while try await history.loadMore(token: "secret") {}
        let levels = await history.levels
        XCTAssertEqual(levels.first!, first, accuracy: 900)
        XCTAssertEqual(levels.end!, noon, accuracy: 900)
        // Five weeks with values, and four without them.
        XCTAssertEqual(cloud.requests.count, 9)

        // The requests of a day are few, so a quarter of an hour isn't worth one.
        let soon = Cloud(first: first)
        _ = try await self.history(soon, now: noon + 900).loadMore(token: "secret")
        XCTAssertTrue(soon.requests.isEmpty)

        // Opened again an hour later, only the new values are asked for.
        let later = Cloud(first: first)
        let reopened = try self.history(later, now: noon + 3600)
        while try await reopened.loadMore(token: "secret") {}
        XCTAssertEqual(later.requests.count, 1)
        let end = await reopened.levels.end
        XCTAssertEqual(end!, noon + 3600, accuracy: 900)
    }

    func testARefusalOfOldValuesIsTheirEnd() async throws {
        let cloud = Cloud(first: noon - 14 * 86400, refusesOld: true)
        let history = try history(cloud)
        while try await history.loadMore(token: "secret") {}
        XCTAssertEqual(cloud.requests.count, 6)
        let first = await history.levels.first
        XCTAssertEqual(first!, noon - 14 * 86400, accuracy: 900)
    }

    func testReadsOnlyTheMonitorThatTheAppShows() async throws {
        let cloud = Cloud(first: noon - 86400)
        _ = try await history(cloud).loadMore(token: "secret")
        XCTAssertTrue(cloud.requests[0].url!.path.contains("/awair-element/1234/"))
        let other = try history(cloud, monitor: "awair-element_99")
        // Nothing is taken over from the first one.
        let first = await other.levels.first
        XCTAssertNil(first)
        do {
            _ = try await history(cloud, monitor: "awair-element_5").loadMore(token: "secret")
            XCTFail("took another monitor")
        } catch { XCTAssertEqual(error as? AwairCloudError, .noMonitor) }
    }

    func testStopsAtTheDailyLimitWithoutLosingAnything() async throws {
        let cloud = Cloud(first: noon - 60 * 86400, quota: 3)
        let history = try history(cloud)
        do {
            while try await history.loadMore(token: "secret") {}
            XCTFail("no limit")
        } catch { XCTAssertEqual(error as? AwairCloudError, .dailyLimit) }
        let levels = await history.levels
        XCTAssertEqual(levels.first!, noon - 21 * 86400, accuracy: 900)
    }
}

final class AirAxisTests: XCTestCase {
    func testChemicalsCountInPowersOfTen() {
        let calm = AirMetric.voc.scale(60, 180)
        XCTAssertEqual(calm.lowerBound, log10(50), accuracy: 0.001)
        XCTAssertEqual(calm.upperBound, log10(500), accuracy: 0.001)
        XCTAssertEqual(AirMetric.voc.ticks(calm), [50, 100, 200, 500])
        let wild = AirMetric.voc.scale(20, 45_000)
        XCTAssertEqual(AirMetric.voc.ticks(wild), [100, 1000, 10_000])
        XCTAssertEqual(AirMetric.voc.position(0), 1)
        XCTAssertLessThan(AirMetric.voc.scale(0, 0).lowerBound, AirMetric.voc.scale(0, 0).upperBound)
    }

    func testOtherAxesAreEven() {
        XCTAssertEqual(AirMetric.temperature.scale(18.2, 21.7), 18...22)
        XCTAssertEqual(AirMetric.temperature.ticks(18...22), [18, 19, 20, 21, 22])
        XCTAssertEqual(AirMetric.score.ticks(AirMetric.score.scale(70, 90)), [0, 25, 50, 75, 100])
        XCTAssertEqual(AirMetric.fineDust.scale(1, 9), 0...20)
        XCTAssertEqual(AirMetric.co2.position(800), 800)
    }
}
