import Foundation

public enum PorscheError: Error, Equatable, LocalizedError {
    case wrongCredentials, wrongCaptcha, accountLocked, loginChanged
    case signedOut, noCar, tooManyRequests, carUnavailable, remoteAccessOff, unreachable, unexpected(Int)
    case refused, unconfirmed

    public var errorDescription: String? {
        switch self {
        case .wrongCredentials: "Porsche didn't accept the e-mail or password."
        case .wrongCaptcha: "Porsche didn't accept the text from the picture. Wait a while before you try again."
        case .accountLocked: "Porsche has locked the account. Unlock it at porsche.com first."
        case .loginChanged: "Porsche's sign-in answered in a way this app doesn't know. It may have changed."
        case .signedOut: "Porsche no longer accepts the saved sign-in. Sign in again in the settings."
        case .noCar: "There is no car in this Porsche account."
        case .tooManyRequests: "Porsche allows no more requests for now. Try again later."
        case .carUnavailable: "The car can't be reached at the moment."
        case .remoteAccessOff: "Remote access is turned off in the car."
        case .unreachable: "Porsche can't be reached. Are you online?"
        case .unexpected(let status): "Porsche answered with error \(status)."
        case .refused: "The car didn't accept the change."
        case .unconfirmed: "The car hasn't confirmed the change yet. Refresh in a few minutes to see whether it arrived."
        }
    }
}

/// Must not follow redirects, because the last one of a login leads into Porsche's own app.
public typealias PorscheSend = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

/// Porsche has no public interface for owners. This is the one of its own app, as pyporscheconnectapi 0.2.11 uses it,
/// so it can stop working at any time. See docs/spikes/taycan.md on the branch of the spike.
public enum Porsche {
    static let loginHost = "identity.porsche.com"
    static let clientID = "XhygisuebbrqQ80byOuU5VncxLIm8E6H"
    static let callback = "https://security.porsche.com/auth/en-GB/app/callback"
    static let api = "https://api.ppa.porsche.com/app/connect/v1/vehicles"
    static let scopes = [
        "openid", "profile", "email", "offline_access", "mbb", "ssodb", "badge", "vin", "dealers", "cars", "charging",
        "manageCharging", "plugAndCharge", "climatisation", "manageClimatisation", "pid:user_profile.porscheid:read",
        "pid:user_profile.name:read", "pid:user_profile.vehicles:read", "pid:user_profile.dealers:read",
        "pid:user_profile.emails:read", "pid:user_profile.phones:read", "pid:user_profile.addresses:read",
        "pid:user_profile.birthdate:read", "pid:user_profile.locale:read", "pid:user_profile.legal:read",
    ]

    /// Every call starts without cookies. They tie the steps of one login together and stay in memory.
    public static func live() -> PorscheSend {
        let session = URLSession(configuration: .ephemeral)
        return { request in
            let (data, response) = try await session.data(for: request, delegate: NoRedirects())
            guard let response = response as? HTTPURLResponse else { throw PorscheError.unexpected(0) }
            return (data, response)
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }

    static func request(_ url: URL, form: [String: String]? = nil) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("de.porsche.one/21.26.46-row+195601 (android)", forHTTPHeaderField: "User-Agent")
        request.setValue("41843fb4-691d-4970-85c7-2673e8ecef40", forHTTPHeaderField: "X-Client-ID")
        // Porsche has sent broken zstd.
        request.setValue("gzip, deflate", forHTTPHeaderField: "Accept-Encoding")
        if let form {
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(encode(form).utf8)
        }
        return request
    }

    static func encode(_ form: [String: String]) -> String {
        form.sorted { $0.key < $1.key }.map { "\(escaped($0.key))=\(escaped($0.value))" }.joined(separator: "&")
    }

    static func escaped(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }

    /// Errors never carry the address, because it can contain the car's identity.
    static func perform(_ request: URLRequest, _ send: PorscheSend) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as PorscheError {
            throw error
        } catch {
            throw PorscheError.unreachable
        }
    }
}

/// Opens Porsche's interface. The second part lasts for a long time and belongs in the keychain.
public struct PorscheToken: Equatable, Sendable {
    let access: String
    let expires: Date
    public let refresh: String

    init?(_ data: Data, previous: String?, now: Date) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = object["access_token"] as? String, let refresh = object["refresh_token"] as? String ?? previous else { return nil }
        self.access = access
        self.refresh = refresh
        expires = now.addingTimeInterval((object["expires_in"] as? NSNumber)?.doubleValue ?? 0)
    }
}
