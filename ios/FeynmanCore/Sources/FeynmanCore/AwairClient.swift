import Foundation

/// The latest values of an Awair air quality monitor. Which ones exist depends on the model.
public struct AirReading: Codable, Equatable, Sendable {
    /// Awair's own overall rating, from 0 to 100.
    public var score: Double?
    public var temperatureC: Double?
    public var humidityPercent: Double?
    public var co2ppm: Double?
    public var vocPpb: Double?
    public var fineDust: Double?

    enum CodingKeys: String, CodingKey {
        case score, temperatureC = "temp", humidityPercent = "humid", co2ppm = "co2", vocPpb = "voc", fineDust = "pm25"
    }
}

public enum AirRating: Int, Comparable, Sendable {
    case good, fair, poor

    public static func < (a: AirRating, b: AirRating) -> Bool { a.rawValue < b.rawValue }

    /// The German environment agency's limits: harmless below 1000 ppm, unacceptable above 2000 ppm.
    public static func co2(_ ppm: Double) -> AirRating { rate(ppm, 1000, 2000) }
    /// The same agency's hygiene levels for all volatile compounds together, converted to ppb.
    public static func voc(_ ppb: Double) -> AirRating { rate(ppb, 220, 660) }
    /// The WHO's guideline for one day, and its third interim target.
    public static func fineDust(_ density: Double) -> AirRating { rate(density, 15, 37.5) }
    public static func humidity(_ percent: Double) -> AirRating {
        (40...60).contains(percent) ? .good : (30...70).contains(percent) ? .fair : .poor
    }
    public static func temperature(_ celsius: Double) -> AirRating {
        (19...25).contains(celsius) ? .good : (16...28).contains(celsius) ? .fair : .poor
    }

    private static func rate(_ value: Double, _ good: Double, _ fair: Double) -> AirRating {
        value <= good ? .good : value <= fair ? .fair : .poor
    }
}

/// Read-only client for the local interface that has to be switched on in the Awair Home app.
public struct AwairClient: Sendable {
    private let host: String
    private let timeout: TimeInterval
    private let send: HTTPSend

    public init(host: String, timeout: TimeInterval = 5, send: @escaping HTTPSend = HTTP.live) {
        self.host = host
        self.timeout = timeout
        self.send = send
    }

    public func fetch() async throws -> AirReading {
        let request = URLRequest(url: try HTTP.url(host: host, path: "/air-data/latest"), timeoutInterval: timeout)
        let reading = try HTTP.decode(AirReading.self, from: await HTTP.load(request, using: send))
        // Any other device's JSON would decode as an empty reading.
        guard reading.score != nil, reading.temperatureC != nil else { throw DeviceError.unexpectedResponse }
        return reading
    }

    /// The name that the cloud also knows this monitor by, such as "awair-element_1234".
    public func fetchMonitor() async throws -> String {
        struct Config: Decodable {
            let monitor: String
            enum CodingKeys: String, CodingKey { case monitor = "device_uuid" }
        }
        let request = URLRequest(url: try HTTP.url(host: host, path: "/settings/config/data"), timeoutInterval: timeout)
        let monitor = try HTTP.decode(Config.self, from: await HTTP.load(request, using: send)).monitor
        guard monitor.wholeMatch(of: #/[A-Za-z0-9_-]+/#) != nil else { throw DeviceError.unexpectedResponse }
        return monitor
    }

    public static func find(near host: String, timeout: TimeInterval = 3, send: @escaping HTTPSend = HTTP.live) async -> String? {
        await HomeNetworkSearch.find(near: host, port: HomeNetworkSearch.port(of: host)) { candidate in
            (try? await AwairClient(host: candidate, timeout: timeout, send: send).fetch()) != nil
        }
    }
}
