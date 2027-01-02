import Foundation

/// Open-Meteo's past weather and forecast for the area around the house. It comes from weather models, so it isn't what a sensor there would read.
public struct WeatherArchive: Sendable {
    /// Comes with the build, because it isn't for the public code.
    public struct Place: Decodable, Equatable, Sendable {
        let latitude: Double
        let longitude: Double
        let elevation: Double?

        public init(latitude: Double, longitude: Double, elevation: Double? = nil) {
            self.latitude = latitude
            self.longitude = longitude
            self.elevation = elevation
        }
    }

    private struct Answer: Decodable {
        struct Hourly: Decodable {
            let time: [Double]
            let temperature_2m: [Double?]
            let wind_gusts_10m: [Double?]
            let precipitation: [Double?]
        }
        let hourly: Hourly
    }

    private static let forecastDays = 7

    private let place: Place
    private let send: HTTPSend

    public init(place: Place, send: @escaping HTTPSend = HTTP.live) {
        self.place = place
        self.send = send
    }

    func past(_ days: ClosedRange<LocalDay>) async throws -> [AirSample] {
        try await read("https://archive-api.open-meteo.com/v1/archive", ["start_date": days.lowerBound.description, "end_date": days.upperBound.description])
    }

    /// From yesterday on, because the archive can lack the last hours.
    func forecast() async throws -> [AirSample] {
        try await read("https://api.open-meteo.com/v1/forecast", ["past_days": "1", "forecast_days": "\(Self.forecastDays)"])
    }

    private func read(_ address: String, _ time: [String: String]) async throws -> [AirSample] {
        // About a kilometre is exact enough for a model with far larger cells.
        func rounded(_ degrees: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), degrees) }
        var url = URLComponents(string: address)!
        var items = time
        items["latitude"] = rounded(place.latitude)
        items["longitude"] = rounded(place.longitude)
        items["elevation"] = place.elevation.map { "\(Int($0.rounded()))" }
        items["hourly"] = "temperature_2m,wind_gusts_10m,precipitation"
        items["wind_speed_unit"] = "ms"
        items["timeformat"] = "unixtime"
        url.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        let data = try await HTTP.load(URLRequest(url: url.url!, timeoutInterval: 60), using: send)
        let hours = try HTTP.decode(Answer.self, from: data).hourly
        guard [hours.temperature_2m, hours.wind_gusts_10m, hours.precipitation].allSatisfy({ $0.count == hours.time.count }) else { throw DeviceError.unexpectedResponse }
        return Self.quarters(hours.time, temperature: hours.temperature_2m, gusts: hours.wind_gusts_10m, rainfall: hours.precipitation)
    }

    /// The temperature belongs to the full hour, gusts and rain to the hour before it. Quarters without any value are left out.
    static func quarters(_ times: [Double], temperature: [Double?], gusts: [Double?], rainfall: [Double?]) -> [AirSample] {
        times.indices.dropFirst().filter { times[$0] - times[$0 - 1] == 3600 }.flatMap { index in
            (0..<4).map { quarter in
                var values = AirSample.noValues
                if let before = temperature[index - 1], let after = temperature[index] {
                    values[WeatherMetric.temperature.rawValue] = Float(before + (after - before) * (Double(quarter) + 0.5) / 4)
                }
                if let gust = gusts[index] { values[WeatherMetric.wind.rawValue] = Float(gust) }
                // In millimetres an hour.
                if let rain = rainfall[index] { values[WeatherMetric.rainfall.rawValue] = Float(rain) }
                return AirSample(time: times[index - 1] + Double(quarter * AirSeries.step), values: values)
            }
        }.filter { any($0.values .== $0.values) }
    }
}

/// The phone's copy of the archive, so that it asks only for what is new.
public actor WeatherArchiveHistory {
    private static let pause = 3 * 3600.0
    /// Recent days can still change.
    private static let recentDays = 7

    private let file: URL
    private let now: @Sendable () -> Date
    private var series: AirSeries
    private var askedAt = Date.distantPast
    public private(set) var levels: AirLevels

    public init(directory: URL, now: @escaping @Sendable () -> Date = { .now }) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appending(path: "archive-1.bin")
        self.now = now
        // It can all be loaded again.
        series = (try? Data(contentsOf: file)).flatMap(AirSeries.init) ?? AirSeries()
        levels = AirLevels(series)
    }

    /// Returns whether there is anything new. Where the archive has no values yet, the forecast fills in.
    public func update(from archive: WeatherArchive, since first: Double) async throws -> Bool {
        let time = now()
        guard time.timeIntervalSince(askedAt) >= Self.pause || !reaches(first) else { return false }
        askedAt = time
        let days = missingDays(since: first)
        do {
            // Later hours of today would be a forecast.
            async let past = archive.past(days).filter { $0.time + Double(AirSeries.step) <= time.timeIntervalSince1970 }
            async let coming = archive.forecast()
            let forecast = try? await coming
            if forecast == nil { askedAt = .distantPast }
            series.merge(try await past)
            try series.data.write(to: file, options: .atomic)
            var all = series
            all.mergeMissing(forecast ?? [])
            levels = AirLevels(all)
            return true
        } catch {
            // The next visit tries again.
            askedAt = .distantPast
            throw error
        }
    }

    private func reaches(_ first: Double) -> Bool { !series.slots.isEmpty && Double(series.first * AirSeries.step) <= first }

    private func missingDays(since first: Double) -> ClosedRange<LocalDay> {
        let today = LocalDay(now()), start = LocalDay(seconds: first).adding(-1), step = Double(AirSeries.step)
        guard reaches(first) else { return min(start, today)...today }
        let end = LocalDay(seconds: Double(series.first + series.slots.count) * step)
        return min(max(start, end.adding(-Self.recentDays)), today)...today
    }
}
