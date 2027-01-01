import CommonCrypto
import CryptoKit
import Foundation

/// What the router hands out before a login.
struct RouterKey: Equatable, Sendable {
    let modulus: String
    let exponent: String
    let sequence: Int

    /// The router answers with lines of JavaScript, newer ones with JSON.
    init(_ text: String) throws {
        func value(_ name: String) -> String? {
            let pattern = "\"?\(name)\"?\\s*[=:]\\s*\"?([0-9A-Fa-f]+)\"?"
            guard let match = text.range(of: pattern, options: .regularExpression) else { return nil }
            return text[match].split(whereSeparator: { "=:".contains($0) }).last?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        }
        guard let modulus = value("nn"), let exponent = value("ee"), let sequence = value("seq").flatMap({ Int($0) }),
              modulus.count >= 128, modulus.count % 8 == 0
        else { throw DeviceError.unsupportedDevice }
        self.modulus = modulus
        self.exponent = exponent
        self.sequence = sequence
    }
}

/// Encrypts one visit to the router's own pages, which have no TLS. Each visit gets a new key.
struct RouterCipher: Sendable {
    struct Sealed: Equatable {
        let sign: String
        let data: String
    }

    private let secret: SessionKey
    private let router: RouterKey
    private let identity: String

    init(router: RouterKey, password: String, secret: SessionKey = SessionKey()) {
        self.secret = secret
        self.router = router
        identity = Insecure.MD5.hash(data: Data("admin\(password)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func seal(_ text: String, isLogin: Bool = false) throws -> Sealed {
        let data = try secret.seal(text)
        let signed = (isLogin ? "key=\(secret.key)&iv=\(secret.iv)&" : "") + "h=\(identity)&s=\(router.sequence + data.utf8.count)"
        return Sealed(sign: try RawRSA.encrypt(signed, modulus: router.modulus, exponent: router.exponent), data: data)
    }

    func open(_ text: String) throws -> String { try secret.open(text) }
}

/// The AES key of one visit. TP-Link's devices expect it as text, and it has to be a number without leading zeros.
struct SessionKey: Equatable, Sendable {
    var key = SessionKey.digits()
    var iv = SessionKey.digits()

    func seal(_ text: String) throws -> String { try crypt(Data(text.utf8), CCOperation(kCCEncrypt)).base64EncodedString() }

    func open(_ text: String) throws -> String {
        guard let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), !data.isEmpty else {
            throw DeviceError.unexpectedResponse
        }
        return String(decoding: try crypt(data, CCOperation(kCCDecrypt)), as: UTF8.self)
    }

    private static func digits() -> String { (0..<16).map { String(Int.random(in: ($0 == 0 ? 1 : 0)...9)) }.joined() }

    private func crypt(_ input: Data, _ operation: CCOperation) throws -> Data {
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var count = 0
        let status = CCCrypt(
            operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
            Array(key.utf8), kCCKeySizeAES128, Array(iv.utf8), [UInt8](input), input.count, &output, output.count, &count
        )
        guard status == kCCSuccess else { throw DeviceError.unexpectedResponse }
        return Data(output.prefix(count))
    }
}

/// RSA with keys as short as 512 bits. That is weak, but it is what TP-Link's devices speak, and iOS doesn't offer it.
enum RawRSA {
    /// Without padding, as the router wants it.
    static func encrypt(_ text: String, modulus: String, exponent: String) throws -> String {
        try encrypt(Array(text.utf8), modulus, exponent, room: modulus.count / 2) { chunk, size in
            chunk + [UInt8](repeating: 0, count: size - chunk.count)
        }
    }

    /// With the usual random padding (PKCS #1 v1.5), as the Decos want it.
    static func encryptPadded(
        _ text: String, modulus: String, exponent: String, filler: () -> UInt8 = { .random(in: 1...255) }
    ) throws -> String {
        try encrypt(Array(text.utf8), modulus, exponent, room: modulus.count / 2 - 11) { chunk, size in
            [0, 2] + (0..<(size - chunk.count - 3)).map { _ in filler() } + [0] + chunk
        }
    }

    private static func encrypt(
        _ bytes: [UInt8], _ modulus: String, _ exponent: String, room: Int, pad: ([UInt8], Int) -> [UInt8]
    ) throws -> String {
        guard room > 0, let n = words(modulus), let e = UInt32(exponent, radix: 16), e > 0 else { throw DeviceError.unexpectedResponse }
        return stride(from: 0, to: bytes.count, by: room).map { start in
            let padded = pad(Array(bytes[start..<min(start + room, bytes.count)]), modulus.count / 2)
            return hex(power(reduced(words(padded), n), e, n))
        }.joined()
    }

    // Numbers are 32-bit words, the lowest first.

    private static func words(_ hex: String) -> [UInt32]? {
        let digits = Array(hex)
        guard digits.count % 8 == 0 else { return nil }
        let words = stride(from: 0, to: digits.count, by: 8).map { UInt32(String(digits[$0..<$0 + 8]), radix: 16) }
        guard !words.contains(nil) else { return nil }
        return words.compactMap { $0 }.reversed()
    }

    private static func words(_ bytes: [UInt8]) -> [UInt32] {
        stride(from: 0, to: bytes.count, by: 4).map { start in
            bytes[start..<start + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        }.reversed()
    }

    private static func hex(_ number: [UInt32]) -> String { number.reversed().map { String(format: "%08x", $0) }.joined() }

    private static func power(_ base: [UInt32], _ exponent: UInt32, _ n: [UInt32]) -> [UInt32] {
        var result = base
        for bit in (0..<(31 - exponent.leadingZeroBitCount)).reversed() {
            result = product(result, result, n)
            if exponent >> UInt32(bit) & 1 == 1 { result = product(result, base, n) }
        }
        return result
    }

    private static func product(_ a: [UInt32], _ b: [UInt32], _ n: [UInt32]) -> [UInt32] {
        var result = [UInt32](repeating: 0, count: n.count)
        for word in a.reversed() {
            for bit in (0..<32).reversed() {
                result = sum(result, result, n)
                if word >> UInt32(bit) & 1 == 1 { result = sum(result, b, n) }
            }
        }
        return result
    }

    /// For two numbers below n.
    private static func sum(_ a: [UInt32], _ b: [UInt32], _ n: [UInt32]) -> [UInt32] {
        var carry: UInt64 = 0
        let total = zip(a, b).map { x, y -> UInt32 in
            carry += UInt64(x) + UInt64(y)
            defer { carry >>= 32 }
            return UInt32(truncatingIfNeeded: carry)
        }
        return carry > 0 ? difference(total, n) : reduced(total, n)
    }

    private static func reduced(_ a: [UInt32], _ n: [UInt32]) -> [UInt32] {
        var a = a
        while !isLess(a, n) { a = difference(a, n) }
        return a
    }

    private static func isLess(_ a: [UInt32], _ n: [UInt32]) -> Bool {
        for (x, y) in zip(a, n).reversed() where x != y { return x < y }
        return false
    }

    private static func difference(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var borrow: Int64 = 0
        return zip(a, b).map { x, y in
            var value = Int64(x) - Int64(y) - borrow
            borrow = value < 0 ? 1 : 0
            if value < 0 { value += 1 << 32 }
            return UInt32(value)
        }
    }
}
