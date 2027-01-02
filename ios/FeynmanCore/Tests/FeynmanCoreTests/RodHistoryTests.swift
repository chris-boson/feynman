import XCTest
@testable import FeynmanCore

private func day(_ text: String) -> LocalDay { LocalDay(text)! }

final class RodHistoryTests: XCTestCase {
    private let start = Int(LocalDay("2026-01-01")!.start / 900)

    func testAddsUpEnergyAndAveragesTheWater() {
        var series = RodSeries()
        series.merge([start + 96: RodSample(wattHours: 500, waterC: 50), start + 97: RodSample(wattHours: 100, waterC: 60)])
        series.merge([start: RodSample(wattHours: 1000), start + 96: RodSample(wattHours: 700, waterC: 50)])
        let history = RodHistory(series)
        XCTAssertEqual(history.days.map(\.wattHours), [1000, 800])
        XCTAssertEqual(history.days.map(\.waterC), [nil, 55])
        XCTAssertEqual(history.days.map(\.waterRange), [nil, 50...60])
        XCTAssertEqual(history.months.last?.waterRange, 50...60)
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

    private let start = Int(day("2026-01-01").start / 900)

    private func reading(_ slot: Int, at seconds: Double = 0, _ watts: Double?, _ water: Double?) -> RodReading {
        RodReading(time: Double(start + slot) * 900 + seconds, powerW: watts, waterC: water)
    }

    func testAveragesReadingsAndBridgesShortBreaks() {
        let samples = RodReading.quarters([
            reading(0, 1000, 50), reading(0, at: 600, 3000, 52), reading(2, 0, 55), reading(6, 0, 60), reading(11, 0, 70),
        ])
        XCTAssertEqual(samples[start], RodSample(wattHours: 500, waterC: 51))
        XCTAssertEqual(samples[start + 1], RodSample(wattHours: 250, waterC: 53))
        XCTAssertEqual(samples[start + 4], RodSample(wattHours: 0, waterC: 57.5))
        XCTAssertNil(samples[start + 8])
        XCTAssertEqual(samples.count, 8)
    }

    func testMyPVsValuesWinAndOwnOnesFollow() async throws {
        let measured = [start: RodSample(wattHours: 700, waterC: 50), start + 1: RodSample(wattHours: 700, waterC: 51)]
        let store = try RodStore(directory: directory, measured: measured)
        try await store.add([reading(1, 400, 40), reading(2, 400, 41)])
        let again = try RodStore(directory: directory, measured: measured)
        // What the store has dropped since stays.
        try await again.add([reading(3, 800, 42)])
        let history = RodHistory(await again.series), official = again.measured
        XCTAssertEqual(history.sum(from: 0, to: 4e9).wattHours, 1700)
        XCTAssertEqual(RodHistory(official).sum(from: 0, to: 4e9).wattHours, 1400)
        XCTAssertEqual(official.lastDay, day("2026-01-01"))
        let empty = try RodStore(directory: directory.appending(path: "new"))
        let none = await empty.series
        XCTAssertNil(none.lastDay)
    }

    func testAppAndWidgetKeepTheirOwnReadings() {
        let name = UUID().uuidString, store = SharedStore(defaults: UserDefaults(suiteName: name)!)
        defer { UserDefaults().removePersistentDomain(forName: name) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.record(HeatingRodState(powerW: 100, waterTempC: 50), at: now, by: "app")
        store.record(HeatingRodState(powerW: 200, waterTempC: 50), at: now + 60, by: "app")
        store.record(HeatingRodState(powerW: 300, waterTempC: nil), at: now + 30, by: "widget")
        store.record(HeatingRodState(powerW: nil, waterTempC: nil), at: now + 600, by: "app")
        store.record(HeatingRodState(powerW: 400, waterTempC: 51), at: now + 300, by: "app")
        XCTAssertEqual(store.rodReadings.map(\.powerW), [100, 300, 400])
    }
}

final class HeatSourceTests: XCTestCase {
    /// Quarter hours from the given time on: temperature, and the rod's power in watts.
    private func history(_ start: String, _ samples: [(Double?, Double)], sun: Sunshine = Sunshine()) -> RodHistory {
        var series = RodSeries()
        let first = Int((try! Date(start, strategy: .iso8601)).timeIntervalSince1970 / 900)
        series.merge(Dictionary(uniqueKeysWithValues: samples.enumerated().map { (first + $0, RodSample(wattHours: $1.1 / 4, waterC: $1.0)) }))
        return RodHistory(series, sun: sun)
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

    /// The inverter's log with that much solar power in some hours.
    private func sun(_ hours: [(String, Double)]) -> Sunshine {
        let rows = hours.flatMap { start, watts in
            (1...12).map { LogRow(time: try! Date(start, strategy: .iso8601) + Double($0) * 300, solarW: watts, houseFromSolarW: watts, inverterW: watts, houseW: watts) }
        }
        var series = HourlySeries()
        series.merge(FlowSum.bins(rows, seconds: 3600))
        return Sunshine(FlowHistory(hours: series))
    }

    func testPanelsNeedSunInThisHourOrTheOneBefore() {
        let slow: [(Double?, Double)] = [(20, 0), (21, 0)]
        XCTAssertEqual(sources(history("2026-06-10T09:00:00Z", slow, sun: sun([("2026-06-10T08:00:00Z", 100), ("2026-06-10T09:00:00Z", 620)]))), [nil, .panels])
        XCTAssertEqual(sources(history("2026-06-10T09:00:00Z", slow, sun: sun([("2026-06-10T08:00:00Z", 620), ("2026-06-10T09:00:00Z", 100)]))), [nil, .panels])
        XCTAssertEqual(sources(history("2026-06-10T09:00:00Z", slow, sun: sun([("2026-06-10T07:00:00Z", 620), ("2026-06-10T08:00:00Z", 100), ("2026-06-10T09:00:00Z", 580)]))), [nil, .unknown])
    }

    /// Only that day's total, as in the years before the log.
    private func sun(_ date: String, solar: Double) -> Sunshine {
        var amounts = EnergyAmounts()
        amounts.solar = solar
        amounts.houseFromSolar = solar
        // Any log makes the days before it daily totals.
        var log = HourlySeries()
        log.merge(FlowSum.bins([LogRow(time: Date(timeIntervalSince1970: day("2025-05-16").start + 300), solarW: 0, houseFromSolarW: 0, inverterW: 0, houseW: 0)], seconds: 3600))
        return Sunshine(FlowHistory(hours: log, totals: [day(date): amounts]))
    }

    func testWithoutHoursTheSunMustBeHighOnASunnyDay() {
        func sources(_ start: String, solar: Double) -> [HeatSource?] {
            self.sources(history(start, [(20, 0), (21, 0)], sun: sun(String(start.prefix(10)), solar: solar)))
        }
        XCTAssertEqual(sources("2024-12-20T11:00:00Z", solar: 4900), [nil, .panels])
        XCTAssertEqual(sources("2024-12-20T11:00:00Z", solar: 4800), [nil, .unknown])
        // Still light, but the sun is low.
        XCTAssertEqual(sources("2024-12-20T14:30:00Z", solar: 9000), [nil, .unknown])
    }

    func testThePanelsProbablyHelpTheRodInStrongSun() {
        func sources(_ start: String, solar: Double) -> [HeatSource?] {
            self.sources(history(start, [(40, 0), (44, 2000)], sun: sun(String(start.prefix(10)), solar: solar)))
        }
        XCTAssertEqual(sources("2024-06-10T11:00:00Z", solar: 40_000), [nil, .rodAndPanels])
        XCTAssertEqual(sources("2024-06-10T11:00:00Z", solar: 10_000), [nil, .rod])
        XCTAssertEqual(sources("2024-06-10T05:30:00Z", solar: 40_000), [nil, .rod])
        XCTAssertEqual(sources("2024-12-20T11:00:00Z", solar: 15_000), [nil, .rod])
    }

    func testPanelsSeenThatDayAlsoHelpTheRod() {
        // Seen an hour before noon, so they help around noon, but not in the evening.
        let seen: [(Double?, Double)] = [(40, 0), (40.5, 0), (41, 0), (45, 2000)]
        XCTAssertEqual(sources(history("2026-09-27T10:00:00Z", seen)), [nil, .panels, .panels, .rodAndPanels])
        let evening = Array(repeating: (Double?.some(41), 0.0), count: 20) + [(45, 2000)]
        XCTAssertEqual(sources(history("2026-09-27T10:00:00Z", Array(seen.prefix(3)) + evening)).last ?? nil, HeatSource.rod)
        // A single rise can be chance.
        XCTAssertEqual(sources(history("2026-09-27T10:00:00Z", [(40, 0), (40.5, 0), (45, 2000)])), [nil, .panels, .rod])
    }

    func testAHotTankGoesOnWarmingAfterTheBurner() {
        func last(_ water: Double, quartersLater: Int) -> HeatSource? {
            // The rod shows that the boiler doesn't hold the tank any more.
            let burner: [(Double?, Double)] = [(45, 0), (58, 0), (40, 3000)]
            let pause = Array(repeating: (Optional(water), 0.0), count: quartersLater - 2)
            let all = history("2026-06-10T09:00:00Z", burner + pause + [(water + 0.5, 0)])
            return all.water(at: all.days[0].start + 11 * 3600 + Double(quartersLater + 1) * 900)?.source
        }
        XCTAssertEqual(last(55, quartersLater: 96), .unknown)
        XCTAssertEqual(last(54.9, quartersLater: 96), .panels)
        XCTAssertEqual(last(55, quartersLater: 192), .unknown)
        XCTAssertEqual(last(55, quartersLater: 193), .panels)
    }

    func testTheBoilerHoldsTheTanksTemperature() {
        // Warm, a dip that recovers, level, and then the heating takes the warmth.
        let water = [22.0, 30, 40, 50, 58, 59, 56, 57.8, 58.9, 59, 59, 59, 58.9, 58.9, 58.9, 58.9, 58.9, 47, 41, 38, 35, 33, 31, 30, 29]
        let all = sources(history("2026-11-15T05:00:00Z", water.map { ($0, 0) }))
        XCTAssertEqual(all, [nil] + Array(repeating: .burner, count: 15) + Array(repeating: nil, count: 9))
    }

    func testAHotTankWithoutTheBurnerIsNotHeld() {
        let all = sources(history("2026-07-10T18:00:00Z", Array(repeating: (60, 0), count: 8)))
        XCTAssertEqual(all, Array(repeating: nil, count: 8))
    }

    func testFillsGapsWhileTheTankIsHot() {
        let start: [(Double?, Double)] = [(22, 0), (30, 0), (40, 0), (50, 0), (58, 0), (59, 0)]
        func hours(_ rest: [(Double?, Double)]) -> Double? { history("2026-11-15T01:00:00Z", start + rest).days[0].hours[.burner] }
        let gap = Array(repeating: (Double?.none, 0.0), count: 8)
        XCTAssertEqual(hours(gap + [(59, 0)]), 3.5)
        // It stopped somewhere in between.
        XCTAssertEqual(hours(gap + [(40, 0)]), 2.25)
        XCTAssertEqual(hours(Array(repeating: (nil, 0), count: 33) + [(59, 0)]), 1.25)
    }

    func testFindsTheBurnerBetweenReadingsFarApart() {
        func hours(_ start: String) -> Double? {
            history(start, [(25, 0)] + Array(repeating: (Double?.none, 0.0), count: 8) + [(58, 0), (58, 0)]).days[0].hours[.burner]
        }
        XCTAssertEqual(hours("2026-11-15T02:00:00Z"), 1.5)
        // By day it may have been the panels.
        XCTAssertNil(hours("2026-06-10T09:00:00Z"))
    }

    func testKnowsHowHighTheSunIs() {
        func height(_ time: String) -> Double { Sunshine.height(at: try! Date(time, strategy: .iso8601).timeIntervalSince1970 + 450) }
        XCTAssertEqual(height("2026-12-21T12:00:00Z"), 18.01, accuracy: 0.01)
        XCTAssertEqual(height("2024-03-20T16:00:00Z"), 12.93, accuracy: 0.01)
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
        let store = try RodStore(directory: directory, measured: WaterSeed.load(file))
        let history = RodHistory(await store.series)
        XCTAssertEqual(history.water(at: day("2026-01-01").start)?.degrees, 20.5)
        XCTAssertNil(history.water(at: day("2026-01-01").start + 900))
        XCTAssertEqual(history.days.map(\.wattHours), [100])
        XCTAssertEqual(WaterSeed.load(directory.appending(path: "missing.json")), [:])
    }
}
