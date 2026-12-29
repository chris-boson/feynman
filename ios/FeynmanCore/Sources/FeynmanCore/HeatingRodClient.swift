import Foundation

/// Read-only client for a my-PV AC ELWA / AC THOR heating rod.
public struct HeatingRodClient: Sendable {
    private let host: String
    private let timeout: TimeInterval
    private let attempts: Int
    private let send: HTTPSend

    // It sits behind a Wi-Fi repeater that drops the odd request, so it is asked twice.
    public init(host: String, timeout: TimeInterval = 5, attempts: Int = 2, send: @escaping HTTPSend = HTTP.live) {
        self.host = host
        self.timeout = timeout
        self.attempts = attempts
        self.send = send
    }

    public func fetchState() async throws -> HeatingRodState {
        let raw = try await get("/data.jsn")
        guard let device = raw["device"] as? String, device.hasPrefix("AC ELWA") || device.hasPrefix("AC THOR") else {
            throw DeviceError.unsupportedDevice
        }
        // Tenths of a degree are assumed, as in the web version.
        return HeatingRodState(
            powerW: Self.number(raw["power"]),
            waterTempC: Self.number(raw["temp1"]).map { $0 / 10 }
        )
    }

    // The device sends null and the string "null" for missing values.
    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    private func get(_ path: String) async throws -> [String: Any] {
        do {
            return try await getOnce(path)
        } catch is DeviceError where attempts > 1 {
            return try await getOnce(path)
        }
    }

    private func getOnce(_ path: String) async throws -> [String: Any] {
        let request = URLRequest(url: try HTTP.url(host: host, path: path), timeoutInterval: timeout)
        // The device sometimes puts raw control characters into its strings, which JSON doesn't allow.
        let data = Data(try await HTTP.load(request, using: send).map { $0 < 0x20 ? 0x20 : $0 })
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DeviceError.unexpectedResponse
        }
        return json
    }
}
