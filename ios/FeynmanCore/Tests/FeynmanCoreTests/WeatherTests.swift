import XCTest
@testable import FeynmanCore

private let key: [UInt8] = (0..<1024).map { UInt8(($0 * 7 + 3) % 256) }
private let access = WeatherAccess(key: key, eui: 42)
/// 1 July 2026, 12:00 in Berlin.
private let noon = 1_782_900_000.0

/// A record as the hub sends it. Its time is the clock on its wall, counted from 2000.
private func stationRow(_ time: Double, offset: Double = 7200, wind: UInt8 = 7, light: UInt8 = 41, rain: UInt8 = 0, temperature: UInt8 = 120, flag: UInt8 = 0) -> Data {
    var data = withUnsafeBytes(of: UInt32(time + offset - 946_684_800).littleEndian) { Data($0) }
    var values = [UInt8](repeating: 0xFF, count: 32)
    values[0] = wind
    values[1] = light
    values[7] = rain
    values[8] = temperature
    data.append(contentsOf: values + [flag])
    return data
}

final class WeatherTests: XCTestCase {
    func testReadsARecord() {
        let samples = WeatherSample.parse(stationRow(noon) + Data([0]))
        XCTAssertEqual(samples, [WeatherSample(time: noon, wind: 3.5, light: 20.5, temperature: 20, isRaining: false)])
    }

    func testKnowsWinterTimeAndMissingValues() {
        let winter = noon + 183 * 86400
        let samples = WeatherSample.parse(stationRow(winter, offset: 3600, wind: 0xFF, rain: 1))
        XCTAssertEqual(samples, [WeatherSample(time: winter, wind: nil, light: 20.5, temperature: 20, isRaining: true)])
    }

    func testSkipsUnusableRecordsAndSorts() {
        var unset = stationRow(noon)
        unset.replaceSubrange(0..<4, with: [0xFF, 0xFF, 0xFF, 0xFF])
        let data = stationRow(noon + 60) + unset + stationRow(noon, flag: 30) + stationRow(noon) + stationRow(noon + 60)
        XCTAssertEqual(WeatherSample.parse(data).map(\.time), [noon, noon + 60])
    }

    func testAsksOnlyInTheHubsCode() async throws {
        let fake = FakeDevice(["/postMessage": []])
        let station = WeatherStation(host: "hub", access: access, now: { Date(timeIntervalSince1970: noon) }) { request in
            _ = try await fake.send(request)
            return (stationRow(noon), 200)
        }
        let samples = try await station.read(.week)
        XCTAssertEqual(samples.count, 1)
        let body = try XCTUnwrap(fake.requests.first?.httpBody)
        let plain = Data(body.enumerated().map { $1 ^ key[$0 % 1024] })
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: plain) as? NSDictionary)
        XCTAssertEqual(json, [
            "action": "sensorValueExportWeekly", "changeIds": [] as NSArray,
            "parameters": ["eui": 42, "connectionType": 0, "sensorId": 255, "day": 1, "month": 7, "year": 26],
        ])
    }

    func testAnErrorOfTheHubIsNoWeather() async {
        let error = Data(#"{"status":5}"#.utf8).enumerated().map { $1 ^ key[$0 % 1024] }
        let station = WeatherStation(host: "hub", access: access) { _ in (Data(error), 200) }
        do {
            _ = try await station.read(.now)
            XCTFail("No error")
        } catch { XCTAssertEqual(error as? DeviceError, .refused(5)) }
    }

    func testQuartersKeepTheStrongestWind() {
        let samples = [(0.0, 2.0), (60, 6), (120, 1), (900, 3)].map { WeatherSample(time: noon + $0, wind: $1, light: 10 * $1, temperature: nil, isRaining: $1 == 6) }
        let quarters = WeatherSample.quarters(samples)
        XCTAssertEqual(quarters.map(\.time), [noon, noon + 900])
        XCTAssertEqual(quarters[0].values[WeatherMetric.wind.rawValue], 6)
        XCTAssertEqual(quarters[0].values[WeatherMetric.light.rawValue], 30)
        XCTAssertEqual(quarters[0].values[WeatherMetric.rain.rawValue], 1)
        XCTAssertTrue(quarters[0].values[WeatherMetric.temperature.rawValue].isNaN)
    }

    func testAnHourlyValueFillsItsHourButNothingFiner() {
        var series = AirSeries()
        series.merge(WeatherSample.quarters([WeatherSample(time: noon, wind: 1, light: nil, temperature: nil, isRaining: false)]))
        // The hub stamps an hour at its end, and its clock is some minutes slow.
        series.mergeMissing(WeatherSample.hourly([WeatherSample(time: noon + 3593, wind: 9, light: nil, temperature: nil, isRaining: false)]))
        let wind = series.slots.map { $0[WeatherMetric.wind.rawValue] }
        XCTAssertEqual(wind, [1, 9, 9, 9])
    }

    func testKeepsItsOwnCopy() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "weather-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let seed = [WeatherSample(time: noon - 86400, wind: 4, light: nil, temperature: nil, isRaining: false)]
        let asked = Asked()
        let clock: @Sendable () -> Date = { Date(timeIntervalSince1970: noon + 1800) }
        let station = WeatherStation(host: "hub", access: access, now: clock) { request in
            asked.count += 1
            return (stationRow(noon - 900) + stationRow(noon) + stationRow(noon + 900), 200)
        }
        let history = try WeatherHistory(directory: directory, seed: { seed }, now: clock)
        let first = await history.levels.first
        XCTAssertEqual(first, noon - 86400)
        let early = await history.measured
        XCTAssertNil(early)
        let isNew = try await history.update(from: station)
        XCTAssertTrue(isNew)
        let again = try await history.update(from: station)
        XCTAssertFalse(again)
        let measured = await history.measured
        XCTAssertNotNil(measured)
        XCTAssertEqual(asked.count, 1)

        let reopened = try WeatherHistory(directory: directory, seed: { [] }, now: clock)
        let levels = await reopened.levels
        XCTAssertEqual(levels.first, noon - 86400)
        // The first quarter of an answer may have begun before it.
        XCTAssertNil(levels.summary(.wind, in: Viewport(start: noon - Viewport.shortest, end: noon)))
        XCTAssertEqual(levels.summary(.wind, in: Viewport(start: noon, end: noon + 1800))?.high, 3.5)
    }

    private final class Asked: @unchecked Sendable { var count = 0 }
}

final class WeatherArchiveTests: XCTestCase {
    private func answer(_ times: [Double], _ temperature: [String], _ gusts: [String]) -> String {
        #"{"hourly":{"time":[\#(times.map { String(Int($0)) }.joined(separator: ","))],"temperature_2m":[\#(temperature.joined(separator: ","))],"wind_gusts_10m":[\#(gusts.joined(separator: ","))],"precipitation":[\#(times.map { _ in "0.5" }.joined(separator: ","))]}}"#
    }

    private let place = WeatherArchive.Place(latitude: 12.3456, longitude: 7.891, elevation: 499.6)

    func testAsksForARoundedPlace() async throws {
        let fake = FakeDevice(["/v1/archive": [(200, answer([noon], ["1"], ["2"]))]])
        _ = try await WeatherArchive(place: place, send: fake.send).past(LocalDay("2026-06-30")!...LocalDay("2026-07-01")!)
        let url = try XCTUnwrap(fake.requests.first?.url)
        XCTAssertEqual(url.host, "archive-api.open-meteo.com")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) }), [
            "latitude": "12.35", "longitude": "7.89", "elevation": "500", "start_date": "2026-06-30", "end_date": "2026-07-01",
            "hourly": "temperature_2m,wind_gusts_10m,precipitation", "wind_speed_unit": "ms", "timeformat": "unixtime",
        ])
    }

    func testGustsBelongToTheHourBefore() {
        let samples = WeatherArchive.quarters([noon, noon + 3600, noon + 7200], temperature: [10, 14, nil], gusts: [1, 8, 9], rainfall: [0, 0.4, nil])
        XCTAssertEqual(samples.map(\.time), (0..<8).map { noon + Double($0) * 900 })
        XCTAssertEqual(samples.prefix(4).map { $0.values[WeatherMetric.temperature.rawValue] }, [10.5, 11.5, 12.5, 13.5])
        XCTAssertEqual(samples.map { $0.values[WeatherMetric.wind.rawValue] }, [8, 8, 8, 8, 9, 9, 9, 9])
        XCTAssertTrue(samples[4].values[WeatherMetric.temperature.rawValue].isNaN)
        XCTAssertTrue(samples[0].values[WeatherMetric.light.rawValue].isNaN)
        XCTAssertEqual(samples[3].values[WeatherMetric.rainfall.rawValue], 0.4)
        XCTAssertEqual(WeatherArchive.quarters([noon, noon + 3600], temperature: [1, nil], gusts: [1, nil], rainfall: [1, nil]), [])
    }

    func testAddsUpTheRain() {
        let midnight = LocalDay("2026-07-01")!.start, times = (0...48).map { midnight + Double($0) * 3600 }
        var series = AirSeries()
        series.merge(WeatherArchive.quarters(times, temperature: times.map { _ in nil }, gusts: times.map { _ in nil }, rainfall: times.map { _ in 0.5 }))
        let levels = AirLevels(series)
        let close = levels.rainfall(in: Viewport(start: midnight, end: midnight + 86400))
        XCTAssertEqual(close.first?.millimetres, 0.5)
        XCTAssertEqual(close.first?.length, 900)
        let month = levels.rainfall(in: Viewport(LocalDay("2026-07-01")!...LocalDay("2026-07-31")!))
        XCTAssertEqual(month.map(\.millimetres), [12, 12])
        XCTAssertEqual(month.first?.length, 86400)
        XCTAssertEqual(levels.totalRainfall(in: Viewport(LocalDay("2026-07-01")!...LocalDay("2026-07-31")!)), 24)
    }

    func testAsksOnlyForNewDaysAndDoesNotKeepTheForecast() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "archive-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        // From ten days ago until an hour that is still to come.
        let times = Array(stride(from: noon - 11 * 86400, through: noon + 7200, by: 3600))
        let fake = FakeDevice([
            "/v1/archive": [(200, answer(times, times.map { _ in "5" }, times.map { _ in "6" }))],
            "/v1/forecast": [(200, answer([noon - 3600, noon, noon + 3600, noon + 7200], ["8", "8", "8", "8"], ["9", "9", "9", "9"]))],
        ])
        let archive = WeatherArchive(place: place, send: fake.send)
        let clock: @Sendable () -> Date = { Date(timeIntervalSince1970: noon + 1000) }
        let history = try WeatherArchiveHistory(directory: directory, now: clock)
        let isNew = try await history.update(from: archive, since: noon - 10 * 86400)
        XCTAssertTrue(isNew)
        let again = try await history.update(from: archive, since: noon - 10 * 86400)
        XCTAssertFalse(again)
        let end = await history.levels.end
        XCTAssertEqual(end, noon + 7200)
        let levels = await history.levels
        let around = levels.points(.wind, in: Viewport(start: noon - 5400, end: noon + 7200)).filter { $0.time > noon - 900 && $0.time < noon + 2700 }
        // The archive comes first, where it has values.
        XCTAssertEqual(around.map(\.mean), [6, 6, 9, 9])

        let reopened = try WeatherArchiveHistory(directory: directory, now: clock)
        let kept = await reopened.levels.end
        XCTAssertEqual(kept, noon + 900)
        _ = try await reopened.update(from: archive, since: noon - 10 * 86400)
        func start(_ request: URLRequest) -> String? { URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "start_date" }?.value }
        XCTAssertEqual(fake.requests.filter { $0.url?.path == "/v1/archive" }.map(start), ["2026-06-20", "2026-06-24"])
    }
}
