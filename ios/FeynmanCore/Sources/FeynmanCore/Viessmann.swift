import Foundation

public enum ViessmannError: Error, Equatable, LocalizedError {
    case signInFailed, signedOut, noBoiler, boilerOffline, tooManyRequests, unreachable, unexpected(Int)
    case cannotSwitch, refused, unconfirmed

    public var errorDescription: String? {
        switch self {
        case .signInFailed: "Viessmann didn't complete the sign-in. Try again."
        case .signedOut: "Viessmann no longer accepts the saved sign-in. Sign in again in the settings."
        case .noBoiler: "There is no boiler in this Viessmann account."
        case .boilerOffline: "Viessmann can't reach the boiler at the moment."
        case .tooManyRequests: "Viessmann allows no more requests for now. Try again later."
        case .unreachable: "Viessmann can't be reached. Are you online?"
        case .unexpected(let status): "Viessmann answered with error \(status)."
        case .cannotSwitch: "The boiler doesn't allow this change at the moment."
        case .refused: "Viessmann didn't accept the change."
        case .unconfirmed: "The boiler hasn't confirmed the change yet. Refresh in a few minutes to see whether it arrived."
        }
    }
}

/// Viessmann's official interface for owners. Each of them registers a client of their own in the developer portal.
enum Viessmann {
    static let login = "https://iam.viessmann-climatesolutions.com/idp/v3"
    static let api = "https://api.viessmann-climatesolutions.com/iot/v2"
    /// Nothing answers there. The app reads the code from the address and never opens it.
    static let callback = "http://localhost:4200/"

    static func perform(_ request: URLRequest, _ send: HTTPSend) async throws -> (Data, Int) {
        do {
            return try await send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw ViessmannError.unreachable
        }
    }

    static func token(_ form: [String: String], previous: String?, _ send: HTTPSend) async throws -> OAuthToken? {
        var request = URLRequest(url: URL(string: "\(login)/token")!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(OAuth.encode(form).utf8)
        let (data, status) = try await perform(request, send)
        switch status {
        case 200: break
        case 400, 401, 403: return nil
        case 429: throw ViessmannError.tooManyRequests
        default: throw ViessmannError.unexpected(status)
        }
        guard let token = OAuthToken(data, previous: previous, now: .now) else { throw ViessmannError.unexpected(200) }
        return token
    }
}

/// One sign-in on Viessmann's own page.
public struct ViessmannSignIn: Sendable {
    private let clientID: String
    private let verifier = OAuth.random(48)
    private let state = OAuth.random(16)

    public init(clientID: String) { self.clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var page: URL {
        let query = OAuth.encode([
            "response_type": "code", "client_id": clientID, "redirect_uri": Viessmann.callback, "scope": "IoT offline_access",
            "code_challenge": OAuth.challenge(verifier), "code_challenge_method": "S256", "state": state,
        ])
        return URL(string: "\(Viessmann.login)/authorize?\(query)")!
    }

    public static func isCallback(_ url: URL) -> Bool { url.scheme == "http" && url.host == "localhost" && url.port == 4200 }

    public func finish(_ callback: URL, send: HTTPSend) async throws -> OAuthToken {
        guard OAuth.value("state", in: callback) == state, let code = OAuth.value("code", in: callback) else { throw ViessmannError.signInFailed }
        let form = [
            "grant_type": "authorization_code", "client_id": clientID, "redirect_uri": Viessmann.callback, "code": code, "code_verifier": verifier,
        ]
        guard let token = try await Viessmann.token(form, previous: nil, send) else { throw ViessmannError.signInFailed }
        return token
    }
}
