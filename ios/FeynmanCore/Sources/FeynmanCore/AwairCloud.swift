import Foundation

public enum AwairCloudError: Error, Equatable, LocalizedError {
    case wrongToken, dailyLimit, noMonitor, unreachable, unexpected(Int)

    public var errorDescription: String? {
        switch self {
        case .wrongToken: "Awair didn't accept the token. Check it in the settings."
        case .dailyLimit: "Awair allows only so many requests a day. The rest follows tomorrow."
        case .noMonitor: "The Awair in your home isn't in the account of this token."
        case .unreachable: "Awair's cloud can't be reached. Are you online?"
        case .unexpected(let status): "Awair's cloud answered with error \(status)."
        }
    }
}

/// Mean values over a quarter of an hour. A sensor without a value is not a number.
public struct AirSample: Equatable, Sendable {
    public let time: Double
    public let values: SIMD8<Float>
    static let noValues = SIMD8<Float>(repeating: .nan)
}

/// Read-only client for the past values, which the monitor itself doesn't keep.
public struct AwairCloud: Sendable {
    public struct Monitor: Codable, Equatable, Sendable, Identifiable {
        let name: String?
        let deviceType: String
        let deviceId: Int

        /// The same as the monitor's own `device_uuid`.
        public var id: String { "\(deviceType)_\(deviceId)" }
        /// What the owner called it.
        public var label: String { name.flatMap { $0.isEmpty ? nil : $0 } ?? "Awair \(deviceId)" }
    }

    /// The longest stretch that one request may ask for.
    static let longest = 7 * 86400.0
    private static let base = URL(string: "https://developer-apis.awair.is/v1/users/self/devices")!

    private let token: String
    private let send: HTTPSend

    public init(token: String, send: @escaping HTTPSend = HTTP.live) {
        self.token = token
        self.send = send
    }

    public func monitors() async throws -> [Monitor] {
        struct Answer: Decodable { let devices: [Monitor] }
        return try await load(Self.base, as: Answer.self).devices
    }

    public func averages(of monitor: Monitor, from: Double, to: Double) async throws -> [AirSample] {
        func text(_ time: Double) -> String { Date(timeIntervalSince1970: time).ISO8601Format() }
        let url = Self.base.appending(path: "\(monitor.deviceType)/\(monitor.deviceId)/air-data/15-min-avg").appending(queryItems: [
            URLQueryItem(name: "from", value: text(from)), URLQueryItem(name: "to", value: text(to)),
            URLQueryItem(name: "limit", value: "672"), URLQueryItem(name: "desc", value: "false"),
            URLQueryItem(name: "fahrenheit", value: "false"),
        ])
        return try await samples(url)
    }

    /// The current values, for a monitor that isn't in this network. Nil if it has been offline for a while.
    public func latest(of monitor: Monitor) async throws -> Reading<AirReading>? {
        let url = Self.base.appending(path: "\(monitor.deviceType)/\(monitor.deviceId)/air-data/latest")
            .appending(queryItems: [URLQueryItem(name: "fahrenheit", value: "false")])
        guard let sample = try await samples(url).first else { return nil }
        func value(_ metric: AirMetric) -> Double? {
            let value = Double(sample.values[metric.rawValue])
            return value.isNaN ? nil : value
        }
        let state = AirReading(
            score: value(.score), temperatureC: value(.temperature), humidityPercent: value(.humidity),
            co2ppm: value(.co2), vocPpb: value(.voc), fineDust: value(.fineDust)
        )
        return Reading(state: state, at: Date(timeIntervalSince1970: sample.time))
    }

    private struct Samples: Decodable {
        struct Point: Decodable {
            struct Sensor: Decodable {
                let comp: String
                let value: Double
            }
            let timestamp: String
            let score: Double?
            let sensors: [Sensor]
        }
        let data: [Point]
    }

    private func samples(_ url: URL) async throws -> [AirSample] {
        try await load(url, as: Samples.self).data.compactMap { point in
            guard let time = Self.time(point.timestamp) else { return nil }
            var values = AirSample.noValues
            if let score = point.score { values[AirMetric.score.rawValue] = Float(score) }
            for sensor in point.sensors {
                if let metric = AirMetric.allCases.first(where: { $0.sensor == sensor.comp }) { values[metric.rawValue] = Float(sensor.value) }
            }
            return AirSample(time: time, values: values)
        }
    }

    private static func time(_ text: String) -> Double? {
        let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? Date.ISO8601FormatStyle().parse(text))
        return date?.timeIntervalSince1970
    }

    private func load<T: Decodable>(_ url: URL, as type: T.Type) async throws -> T {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            return try HTTP.decode(type, from: await HTTP.load(request, using: send))
        } catch DeviceError.unauthorized, DeviceError.http(403) {
            throw AwairCloudError.wrongToken
        } catch DeviceError.http(429) {
            throw AwairCloudError.dailyLimit
        } catch DeviceError.http(let status) {
            throw AwairCloudError.unexpected(status)
        } catch DeviceError.unreachable {
            throw AwairCloudError.unreachable
        }
    }
}
