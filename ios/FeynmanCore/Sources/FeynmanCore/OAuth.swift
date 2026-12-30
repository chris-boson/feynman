import CryptoKit
import Foundation

/// What the sign-ins of Porsche and Viessmann have in common.
enum OAuth {
    static func encode(_ form: [String: String]) -> String {
        form.sorted { $0.key < $1.key }.map { "\(escaped($0.key))=\(escaped($0.value))" }.joined(separator: "&")
    }

    static func escaped(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }

    static func random(_ count: Int) -> String { base64URL(Data((0..<count).map { _ in UInt8.random(in: .min ... .max) })) }

    static func challenge(_ verifier: String) -> String { base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    static func value(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?.first { $0.name == name }?.value
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// Opens an account. The second part lasts for a long time and belongs in the keychain.
public struct OAuthToken: Equatable, Sendable {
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
