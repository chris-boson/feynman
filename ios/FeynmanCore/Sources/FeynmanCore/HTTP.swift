import Foundation

public enum DeviceError: Error, Equatable, LocalizedError {
    case invalidHost
    case unreachable
    case unauthorized
    case http(Int)
    case unexpectedResponse
    case unsupportedDevice
    case refused(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidHost: return "The address isn't valid."
        case .unreachable: return "Not reachable. Are you on your home network or VPN?"
        case .unauthorized: return "The inverter rejected the password."
        case .http(let status): return "The device answered with error \(status)."
        case .unexpectedResponse: return "The device sent an unexpected answer."
        case .unsupportedDevice: return "This isn't an AC ELWA or AC THOR."
        case .refused(let code): return "The hub reported error \(String(code, radix: 16))."
        }
    }
}

public typealias HTTPSend = @Sendable (URLRequest) async throws -> (Data, Int)

public enum HTTP {
    public static let live: HTTPSend = { request in
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    // No cache or cookies on disk: responses carry session tokens.
    private static let session = URLSession(configuration: .ephemeral)

    static func url(host: String, path: String) throws -> URL {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, host.rangeOfCharacter(from: CharacterSet(charactersIn: "/@?# ")) == nil,
              let url = URL(string: "http://\(host)\(path)"), url.host != nil
        else { throw DeviceError.invalidHost }
        return url
    }

    static func load(_ request: URLRequest, using send: HTTPSend) async throws -> Data {
        let data: Data
        let status: Int
        do {
            (data, status) = try await send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw DeviceError.unreachable
        }
        if status == 401 { throw DeviceError.unauthorized }
        guard (200..<300).contains(status) else { throw DeviceError.http(status) }
        return data
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw DeviceError.unexpectedResponse
        }
    }
}
