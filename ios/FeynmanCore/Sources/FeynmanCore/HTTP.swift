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

    /// For devices at home that speak HTTPS with a certificate they made themselves.
    public static let liveAtHome: HTTPSend = { request in
        let (data, response) = try await homeSession.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    // No cache or cookies on disk: responses carry session tokens.
    private static let session = URLSession(configuration: .ephemeral)
    private static let homeSession = URLSession(configuration: .ephemeral, delegate: HomeTrust(), delegateQueue: nil)

    /// Nobody can vouch for a device at a private address. Everywhere else the usual check stays.
    private final class HomeTrust: NSObject, URLSessionDelegate {
        func urlSession(
            _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            let space = challenge.protectionSpace
            guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = space.serverTrust, HTTP.isPrivate(space.host) else {
                return completionHandler(.performDefaultHandling, nil)
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
        }
    }

    static func isPrivate(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, !parts.contains(nil), let first = parts[0], let second = parts[1] else { return false }
        return first == 10 || first == 127 || first == 192 && second == 168 || first == 172 && (16...31).contains(second)
    }

    static func url(host: String, path: String, scheme: String = "http") throws -> URL {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, host.rangeOfCharacter(from: CharacterSet(charactersIn: "/@?# ")) == nil,
              let url = URL(string: "\(scheme)://\(host)\(path)"), url.host != nil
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
