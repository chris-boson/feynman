import CommonCrypto
import CryptoKit
import Foundation

/// The inverter's SCRAM-like login, ported from src/lib/integrations/adapters/kostal/auth.ts.
struct KostalHandshake {
    static let username = "user"

    let proof: Data
    private let protocolKey: SymmetricKey

    init(password: String, clientNonce: String, serverNonce: String, salt: String, rounds: Int) throws {
        guard let saltBytes = Data(base64Encoded: salt), rounds > 0 else { throw DeviceError.unexpectedResponse }
        let salted = try Self.pbkdf2(password: password, salt: saltBytes, rounds: rounds)
        let clientKey = Self.hmac(key: salted, Data("Client Key".utf8))
        let storedKey = Data(SHA256.hash(data: clientKey))

        let authMessage = [
            "n=\(Self.username),r=\(clientNonce)",
            "r=\(serverNonce),s=\(salt),i=\(rounds)",
            "c=biws,r=\(serverNonce)",
        ].joined(separator: ",")
        let signature = Self.hmac(key: storedKey, Data(authMessage.utf8))

        proof = Data(zip(clientKey, signature).map { $0 ^ $1 })
        protocolKey = SymmetricKey(
            data: Self.hmac(key: storedKey, Data("Session Key".utf8) + Data(authMessage.utf8) + clientKey)
        )
    }

    /// The device expects the base64 text of the token to be encrypted, not its decoded bytes.
    func seal(token: String, iv: Data) throws -> (payload: Data, tag: Data) {
        let box = try AES.GCM.seal(Data(token.utf8), using: protocolKey, nonce: AES.GCM.Nonce(data: iv))
        return (box.ciphertext, box.tag)
    }

    static func randomBytes(_ count: Int) -> Data {
        Data((0..<count).map { _ in UInt8.random(in: .min ... .max) })
    }

    private static func hmac(key: Data, _ message: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
    }

    private static func pbkdf2(password: String, salt: Data, rounds: Int) throws -> Data {
        var derived = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            password, password.utf8.count,
            [UInt8](salt), salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            UInt32(rounds),
            &derived, derived.count
        )
        guard status == kCCSuccess else { throw DeviceError.unexpectedResponse }
        return Data(derived)
    }
}
