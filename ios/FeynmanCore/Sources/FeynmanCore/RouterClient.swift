import Foundation

/// Reads a TP-Link LTE router (TL-MR100 and relatives). Each read signs in, asks and signs out again, because the router
/// lets only one in at a time. It never changes a setting and never signs someone else out.
public struct RouterClient: Sendable {
    private let host: String
    private let send: HTTPSend

    public init(host: String, send: @escaping HTTPSend = HTTP.live) {
        self.host = host
        self.send = send
    }

    /// - Parameters:
    ///   - known: the app's own names for devices, by address.
    ///   - triesAnyway: also when the router has counted wrong attempts before.
    public func report(password: String, known: [String: String] = [:], triesAnyway: Bool = false) async throws -> RouterReport {
        // Signing in throws out whoever is there, and the router offers no other way. So look first.
        if try await step(.visitors, isSomeoneSignedIn) { throw RouterError.someoneSignedIn }
        let attempts = try await step(.visitors) { Self.number("currAuthTimes", in: try await load("/", method: "GET")) } ?? 0
        if attempts > 0, !triesAnyway || attempts > 3 { throw RouterError.earlierAttempts(attempts) }

        let cipher = RouterCipher(router: try await step(.key) { try RouterKey(try await load("/cgi/getParm")) }, password: password)
        try await step(.login) { try await signIn(cipher, password) }

        var visit = Visit(client: self, cipher: cipher, token: nil)
        do {
            visit.token = try await step(.token, token)
            let report = try await read(visit, known)
            await visit.signOut()
            return report
        } catch {
            await visit.signOut()
            throw error
        }
    }

    private func read(_ visit: Visit, _ known: [String: String]) async throws -> RouterReport {
        var answers: [RouterAnswers?] = []
        var problem = DeviceError.unexpectedResponse
        for questions in [RouterQuestion.mobile, RouterQuestion.model, RouterQuestion.hosts, RouterQuestion.traffic, RouterQuestion.counting] {
            do {
                answers.append(try await visit.ask(questions))
            } catch let error as DeviceError where error != .unreachable {
                // Not every router knows every object, and one it doesn't know must not cost the others.
                answers.append(nil)
                problem = error
            }
        }
        guard answers.contains(where: { $0 != nil }) else { throw RouterError.failed(.answers, problem) }
        return RouterReport(model: answers[1], mobile: answers[0], hosts: answers[2], traffic: answers[3], counting: answers[4], known: known)
    }

    private func step<Value>(_ step: RouterError.Step, _ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch let error as DeviceError where error != .unreachable && error != .invalidHost {
            throw RouterError.failed(step, error)
        }
    }

    private func isSomeoneSignedIn() async throws -> Bool {
        guard let count = Self.number("isLogined", in: try await load("/cgi/getBusy")) else { throw DeviceError.unexpectedResponse }
        return count != 0
    }

    private func signIn(_ cipher: RouterCipher, _ password: String) async throws {
        let sealed = try cipher.seal("admin\n\(password)", isLogin: true)
        // Once only: every wrong attempt brings the router closer to blocking the login.
        let answer = try await load("/cgi/login?data=\(Self.escaped(sealed.data))&sign=\(sealed.sign)&Action=1&LoginStatus=0", tries: 1)
        switch Self.number("ret", in: answer) {
        case 0: return
        case 71233: throw RouterError.wrongPassword(attempts: Self.number("currAuthTimes", in: answer))
        case let code?: throw RouterError.refused(code)
        case nil: throw DeviceError.unexpectedResponse
        }
    }

    private func token() async throws -> String {
        let page = try await load("/", method: "GET")
        guard let match = page.range(of: #"var token="[^"]+""#, options: .regularExpression) else { throw DeviceError.unexpectedResponse }
        return String(page[match].dropFirst(11).dropLast())
    }

    private struct Visit {
        let client: RouterClient
        let cipher: RouterCipher
        var token: String?

        func ask(_ questions: [RouterQuestion]) async throws -> RouterAnswers {
            let answers = RouterAnswers(try await send(RouterQuestion.body(questions)))
            guard !answers.isEmpty || questions.contains(where: { $0.kind == .list }) else { throw DeviceError.unexpectedResponse }
            return answers
        }

        /// Also when the read was cancelled, otherwise nobody gets in until the router gives up waiting.
        func signOut() async {
            await Task { _ = try? await send(RouterQuestion.logout) }.value
        }

        private func send(_ body: String) async throws -> String {
            let sealed = try cipher.seal(body)
            return try cipher.open(try await client.load("/cgi_gdpr", body: "sign=\(sealed.sign)\r\ndata=\(sealed.data)\r\n", token: token))
        }
    }

    private func load(_ path: String, method: String = "POST", body: String? = nil, token: String? = nil, tries: Int = 3) async throws -> String {
        var request = URLRequest(url: try HTTP.url(host: host, path: path), timeoutInterval: 8)
        request.httpMethod = method
        // It refuses requests that don't seem to come from its own pages.
        request.setValue("http://\(host)/", forHTTPHeaderField: "Referer")
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue(token, forHTTPHeaderField: "TokenID") }
        request.httpBody = body.map { Data($0.utf8) }
        for attempt in 1... {
            do {
                return String(decoding: try await HTTP.load(request, using: send), as: UTF8.self)
            } catch DeviceError.http(let status) where [406, 500].contains(status) && attempt < tries {
                // It says so now and then, and the next try works.
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        throw DeviceError.unreachable
    }

    private static func number(_ name: String, in text: String) -> Int? {
        guard let match = text.range(of: "\\b\(name)\"?\\s*[=:]\\s*\"?-?\\d+", options: .regularExpression) else { return nil }
        return text[match].split(whereSeparator: { "=:".contains($0) }).last.flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))) }
    }

    private static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? text
    }
}
