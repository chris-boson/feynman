import Foundation

/// One moment at the blinds' weather station. Values it didn't have are nil.
public struct WeatherSample: Codable, Equatable, Sendable {
    public let time: Double
    /// In metres a second.
    public let wind: Double?
    /// In thousand lux. The sensor ends at 100.
    public let light: Double?
    public let temperature: Double?
    public let isRaining: Bool?

    public init(time: Double, wind: Double?, light: Double?, temperature: Double?, isRaining: Bool?) {
        self.time = time
        self.wind = wind
        self.light = light
        self.temperature = temperature
        self.isRaining = isRaining
    }
}

extension WeatherSample {
    private static let size = 37
    private static let in2000 = 946_684_800.0

    /// Reads the hub's table: a time, 32 values of a byte each and a flag in every row. Some rows come twice or out of order.
    static func parse(_ data: Data) -> [WeatherSample] {
        let bytes = [UInt8](data)
        var samples: [Double: WeatherSample] = [:]
        for start in stride(from: 0, through: bytes.count - size, by: size) {
            let seconds = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[start + $1]) << (8 * UInt32($1)) }
            let flag = bytes[start + 36]
            guard seconds != .max, flag != 30, flag != 255 else { continue }
            func value(_ place: Int) -> Double? { bytes[start + 4 + place] == 0xFF ? nil : Double(bytes[start + 4 + place]) }
            let time = Self.time(onTheWall: in2000 + Double(seconds))
            samples[time] = WeatherSample(
                time: time, wind: value(0).map { $0 / 2 }, light: value(1).map { $0 / 2 },
                temperature: value(8).map { $0 / 2 - 40 }, isRaining: value(7).map { $0 > 0 }
            )
        }
        return samples.values.sorted { $0.time < $1.time }
    }

    /// The hub counts the seconds on its own clock, so summer time is in there.
    private static func time(onTheWall wall: Double) -> Double {
        let zone = LocalDay.calendar.timeZone
        let guess = wall - Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: wall)))
        return wall - Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: guess)))
    }

    /// The strongest wind of each quarter of an hour, and the average of the rest.
    static func quarters(_ samples: [WeatherSample]) -> [AirSample] {
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        let step = Double(AirSeries.step)
        return Dictionary(grouping: samples) { Int(($0.time / step).rounded(.down)) }.sorted { $0.key < $1.key }.map { slot, samples in
            let rain = samples.compactMap(\.isRaining)
            return AirSample(time: Double(slot) * step, values: packed(
                wind: samples.compactMap(\.wind).max(), light: mean(samples.compactMap(\.light)),
                temperature: mean(samples.compactMap(\.temperature)), isRaining: rain.isEmpty ? nil : rain.contains(true)
            ))
        }
    }

    /// A value for a whole hour. The hub stamps it just before the hour's end.
    static func hourly(_ samples: [WeatherSample]) -> [AirSample] {
        samples.flatMap { sample -> [AirSample] in
            let hour = (sample.time / 3600).rounded(.down) * 3600
            let values = packed(wind: sample.wind, light: sample.light, temperature: sample.temperature, isRaining: sample.isRaining)
            return (0..<4).map { AirSample(time: hour + Double($0 * AirSeries.step), values: values) }
        }
    }

    private static func packed(wind: Double?, light: Double?, temperature: Double?, isRaining: Bool?) -> SIMD8<Float> {
        var values = AirSample.noValues
        values[WeatherMetric.wind.rawValue] = wind.map(Float.init) ?? .nan
        values[WeatherMetric.light.rawValue] = light.map(Float.init) ?? .nan
        values[WeatherMetric.temperature.rawValue] = temperature.map(Float.init) ?? .nan
        values[WeatherMetric.rain.rawValue] = isRaining.map { $0 ? 1 : 0 } ?? .nan
        return values
    }
}

/// What the hub wants to see before it answers. Different for every home, so it isn't in the code.
public struct WeatherAccess: Equatable, Sendable {
    let key: [UInt8]
    /// The weather station's own number, not the hub's.
    let eui: Int

    public init(key: [UInt8], eui: Int) {
        self.key = key
        self.eui = eui
    }

    /// Writes and reads the hub's messages, which are only disguised, not encrypted.
    func disguise(_ data: Data) -> Data {
        guard !key.isEmpty else { return data }
        return Data(data.enumerated().map { $1 ^ key[$0 % key.count] })
    }
}

/// Reads the weather station through the hub's own web interface. The same address also moves blinds and changes settings,
/// so there is no way to send anything but these questions.
public struct WeatherStation: Sendable {
    public enum Question: String, Sendable {
        case now = "sensorValueExportCurrent"
        /// Every minute of the past week.
        case week = "sensorValueExportWeekly"
        /// Every hour of about a year.
        case year = "sensorValueExportMonthly"
    }

    private let host: String
    private let access: WeatherAccess
    private let now: @Sendable () -> Date
    private let send: HTTPSend

    public init(host: String, access: WeatherAccess, now: @escaping @Sendable () -> Date = { .now }, send: @escaping HTTPSend = HTTP.live) {
        self.host = host
        self.access = access
        self.now = now
        self.send = send
    }

    public func read(_ question: Question) async throws -> [WeatherSample] {
        var parameters = ["eui": access.eui, "connectionType": 0, "sensorId": 255]
        if question != .year {
            let today = LocalDay(now())
            parameters.merge(["day": today.day, "month": today.month, "year": today.year % 100]) { $1 }
        }
        var request = URLRequest(url: try HTTP.url(host: host, path: "/postMessage"), timeoutInterval: question == .now ? 8 : 60)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let message: [String: Any] = ["action": question.rawValue, "parameters": parameters, "changeIds": [Int]()]
        request.httpBody = access.disguise(try JSONSerialization.data(withJSONObject: message))

        let answer = try await HTTP.load(request, using: send)
        // Errors are disguised, values aren't.
        if let json = try? JSONSerialization.jsonObject(with: access.disguise(answer)) as? [String: Any] {
            throw (json["status"] as? Int).map { DeviceError.refused($0) } ?? DeviceError.unexpectedResponse
        }
        let samples = WeatherSample.parse(answer)
        guard !samples.isEmpty else { throw DeviceError.unexpectedResponse }
        return samples
    }
}
