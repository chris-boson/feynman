import Foundation

public enum RodCloudError: Error, Equatable, LocalizedError {
    case wrongToken, wrongSerial, noSerial, dailyLimit, unreachable, unexpected(Int)

    public var errorDescription: String? {
        switch self {
        case .wrongToken: "my-PV didn't accept the token. A new one only works after 10 minutes."
        case .wrongSerial: "my-PV doesn't know the heating rod's serial number. Check it in the settings."
        case .noSerial: "The app doesn't know the heating rod's serial number yet. It finds it by itself at home, or you can enter it in the settings."
        case .dailyLimit: "my-PV allows only so many requests a day. The rest follows tomorrow."
        case .unreachable: "my-PV can't be reached. Are you online?"
        case .unexpected(let status): "my-PV answered with error \(status)."
        }
    }
}

/// What happened in a quarter of an hour. Shorter than an hour, because the burner needs only a few to heat the water.
public struct RodSample: Equatable, Sendable {
    public var wattHours: Double?
    public var waterC: Double?

    public init(wattHours: Double? = nil, waterC: Double? = nil) {
        self.wattHours = wattHours
        self.waterC = waterC
    }
}

/// Past values from my-PV's cloud. The token could also control the rod, so this only ever reads.
public struct RodCloud: Sendable {
    /// my-PV answers with at most 3000 values at a time, and 50 times a day.
    static let longest = 30

    private let serial: String
    private let token: String
    private let send: HTTPSend

    public init(serial: String, token: String, send: @escaping HTTPSend = HTTP.live) {
        self.serial = serial
        self.token = token
        self.send = send
    }

    /// Quarter hours since 1970 and what happened in them, both days included.
    public func samples(_ first: LocalDay, _ last: LocalDay) async throws -> [Int: RodSample] {
        guard serial.count == 16, serial.allSatisfy(\.isASCII), serial.allSatisfy(\.isNumber) else { throw RodCloudError.wrongSerial }
        let url = URL(string: "https://api.my-pv.com/api/v1/device/\(serial)/logdata")!.appending(queryItems: [
            URLQueryItem(name: "beginDate", value: first.description), URLQueryItem(name: "endDate", value: last.description),
            URLQueryItem(name: "timezone", value: "Europe/Berlin"), URLQueryItem(name: "interval", value: "15m"),
        ])
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data: Data
        do {
            data = try await HTTP.load(request, using: send)
        } catch let error as DeviceError {
            switch error {
            case .unauthorized, .http(403): throw RodCloudError.wrongToken
            case .http(404), .http(422): throw RodCloudError.wrongSerial
            case .http(429): throw RodCloudError.dailyLimit
            case .http(let status): throw RodCloudError.unexpected(status)
            default: throw RodCloudError.unreachable
            }
        }
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> [Int: RodSample] {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { throw RodCloudError.unexpected(200) }
        // An empty stretch may come as an empty list.
        if let list = object as? [Any], list.isEmpty { return [:] }
        guard let entries = object as? [String: Any] else { throw RodCloudError.unexpected(200) }
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        var samples: [Int: RodSample] = [:]
        for (name, value) in entries {
            guard let time = (try? Date(name, strategy: style)) ?? (try? Date(name, strategy: .iso8601)) else { throw RodCloudError.unexpected(200) }
            let fields = value as? [String: Any]
            func number(_ field: String, _ part: String) -> Double? { ((fields?[field] as? [String: Any])?[part] as? NSNumber)?.doubleValue }
            let sample = RodSample(wattHours: number("i_power", "sum"), waterC: number("i_temp1", "mean").map { $0 / 10 })
            if sample != RodSample() { samples[Int((time.timeIntervalSince1970 / RodSeries.length).rounded(.down))] = sample }
        }
        return samples
    }
}

extension HeatingRodClient {
    /// The number under which my-PV's cloud knows this rod.
    public func fetchSerial() async throws -> String? {
        let raw = try await get("/mypv_dev.jsn")
        let serial = (raw["sn"] as? String) ?? (raw["sn"] as? NSNumber)?.stringValue
        return serial.flatMap { $0.count == 16 ? $0 : nil }
    }
}
