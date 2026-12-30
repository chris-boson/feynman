import CryptoKit
import Foundation

/// One attempt to sign in, the way a browser does it. It never repeats a step by itself, because Porsche locks accounts.
public actor PorscheLogin {
    public enum Step: Equatable, Sendable {
        /// A picture with letters, as a data address, that the owner has to read.
        case captcha(String)
        /// Porsche offers to set up a passkey. Skipping it is the owner's decision.
        case passkey
        case done(PorscheToken)
    }

    private let send: PorscheSend
    private let sleep: @Sendable (Duration) async throws -> Void
    private let verifier = PorscheLogin.random(48)
    private var email = ""
    private var password = ""
    private var state = ""
    private var passkeyPage: (url: URL, form: [String: String])?

    public init(send: @escaping PorscheSend = Porsche.live(), sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.send = send
        self.sleep = sleep
    }

    public func start(email: String, password: String) async throws -> Step {
        self.email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        self.password = password
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let query = Porsche.encode([
            "response_type": "code", "client_id": Porsche.clientID, "redirect_uri": Porsche.callback,
            "audience": "https://api.porsche.com", "scope": Porsche.scopes.joined(separator: " "),
            "code_challenge": challenge, "code_challenge_method": "S256", "state": Self.random(16),
        ])
        let (_, response) = try await load(URL(string: "https://\(Porsche.loginHost)/authorize?\(query)")!)
        guard let next = Self.target(response) else { throw PorscheError.loginChanged }
        if let code = Self.value("code", in: next) { return try await finish(code) }
        guard let state = Self.value("state", in: next) else { throw PorscheError.loginChanged }
        self.state = state
        return try await identify(captcha: nil)
    }

    public func answer(captcha: String) async throws -> Step {
        try await identify(captcha: captcha.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public func skipPasskey() async throws -> Step {
        guard let page = passkeyPage else { throw PorscheError.loginChanged }
        passkeyPage = nil
        let (_, response) = try await load(page.url, form: page.form)
        guard let next = Self.target(response) else { throw PorscheError.loginChanged }
        return try await follow(next)
    }

    private func page(_ name: String) -> URL { URL(string: "https://\(Porsche.loginHost)/u/login/\(name)?\(Porsche.encode(["state": state]))")! }

    private func identify(captcha: String?) async throws -> Step {
        var form = [
            "state": state, "username": email, "js-available": "true", "webauthn-available": "false", "is-brave": "false",
            "webauthn-platform-available": "false", "action": "default",
        ]
        form["captcha"] = captcha
        let (data, response) = try await load(page("identifier"), form: form)
        if response.statusCode == 400 {
            guard captcha == nil else { throw PorscheError.wrongCaptcha }
            guard let image = Self.captchaImage(data) else { throw PorscheError.loginChanged }
            return .captcha(image)
        }
        if response.statusCode == 401 { throw PorscheError.wrongCredentials }
        guard response.statusCode < 400 else { throw PorscheError.loginChanged }

        let secret = password
        password = ""
        let (_, answer) = try await load(page("password"), form: ["state": state, "username": email, "password": secret, "action": "default"])
        if [400, 401].contains(answer.statusCode) { throw PorscheError.wrongCredentials }
        guard let next = Self.target(answer) else { throw PorscheError.loginChanged }
        // Without a pause, Porsche has been seen to start over.
        try await sleep(.milliseconds(2500))
        return try await follow(next)
    }

    private func follow(_ start: URL) async throws -> Step {
        var url = start
        for _ in 0..<10 {
            if let code = Self.value("code", in: url) { return try await finish(code) }
            guard url.host == Porsche.loginHost, url.scheme == "https" else { throw PorscheError.loginChanged }
            let (data, response) = try await load(url)
            if let next = Self.target(response) {
                url = next
            } else if response.statusCode == 200, url.path.hasPrefix("/u/passkey-enrollment"), let form = Self.passkeyForm(data) {
                passkeyPage = (url, form)
                return .passkey
            } else {
                throw PorscheError.loginChanged
            }
        }
        throw PorscheError.loginChanged
    }

    private func finish(_ code: String) async throws -> Step {
        let (data, response) = try await load(URL(string: "https://\(Porsche.loginHost)/oauth/token")!, form: [
            "client_id": Porsche.clientID, "grant_type": "authorization_code", "code": code,
            "redirect_uri": Porsche.callback, "code_verifier": verifier,
        ])
        guard response.statusCode == 200, let token = PorscheToken(data, previous: nil, now: .now) else { throw PorscheError.loginChanged }
        return .done(token)
    }

    private func load(_ url: URL, form: [String: String]? = nil) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await Porsche.perform(Porsche.request(url, form: form), send)
        switch response.statusCode {
        case 423: throw PorscheError.accountLocked
        case 429: throw PorscheError.tooManyRequests
        case 500...: throw PorscheError.unexpected(response.statusCode)
        default: return (data, response)
        }
    }

    private static func target(_ response: HTTPURLResponse) -> URL? {
        guard (300..<400).contains(response.statusCode), let location = response.value(forHTTPHeaderField: "Location") else { return nil }
        return URL(string: location, relativeTo: URL(string: "https://\(Porsche.loginHost)"))?.absoluteURL
    }

    private static func value(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?.first { $0.name == name }?.value
    }

    /// The page keeps its data as encoded JSON in a script.
    private static func context(_ page: Data) -> [String: Any]? {
        let html = String(decoding: page, as: UTF8.self)
        guard let start = html.range(of: "atob(\""), let end = html.range(of: "\"", range: start.upperBound..<html.endIndex),
              let data = Data(base64Encoded: String(html[start.upperBound..<end.lowerBound])) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func captchaImage(_ page: Data) -> String? {
        let screen = context(page)?["screen"] as? [String: Any]
        guard let image = (screen?["captcha"] as? [String: Any])?["image"] as? String,
              // It is shown in a web view, so it must not be able to break out of its attribute.
              image.hasPrefix("data:image/"), image.rangeOfCharacter(from: CharacterSet(charactersIn: "\"<>")) == nil else { return nil }
        return image
    }

    private static func passkeyForm(_ page: Data) -> [String: String]? {
        guard let context = context(page), let state = (context["transaction"] as? [String: Any])?["state"] as? String else { return nil }
        let submitted = (context["untrustedData"] as? [String: Any])?["submittedFormData"] as? [String: Any] ?? [:]
        var form = submitted.mapValues(text)
        form["state"] = state
        form["action"] = "abort-passkey-enrollment"
        form["acul-sdk"] = "@auth0/auth0-acul-js@1.2.0"
        return form
    }

    /// As a browser writes it.
    private static func text(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
        return "\(value)"
    }

    private static func random(_ count: Int) -> String { base64URL(Data((0..<count).map { _ in UInt8.random(in: .min ... .max) })) }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
