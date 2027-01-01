import XCTest
@testable import FeynmanCore

private let modulus = String(repeating: "AB", count: 64)
private let secret = SessionKey(key: "1234567890123456", iv: "6543210987654321")
private let main = "00-00-5E-00-53-A1", other = "00-00-5E-00-53-A2"

/// Seals its answers like a Deco. It can't check the signature, because it has no private key.
private final class FakeDeco: @unchecked Sendable {
    var login = #"{"error_code":0,"result":{"stok":"abc"}}"#
    var loginStatus = 200
    var pointStatus = 200
    var isOver = false
    private(set) var questions: [String] = []
    private(set) var paths: [String] = []

    func send(_ request: URLRequest) throws -> (Data, Int) {
        let url = request.url!.absoluteString, body = String(decoding: request.httpBody!, as: UTF8.self)
        paths.append(url)
        let key = #"["\#(modulus)","010001"]"#
        if url.hasSuffix("form=keys") { return (Data(#"{"error_code":0,"result":{"username":"","password":\#(key)}}"#.utf8), 200) }
        if url.hasSuffix("form=auth") { return (Data(#"{"error_code":0,"result":{"key":\#(key),"seq":123456789}}"#.utf8), 200) }
        let question = try secret.open(body.components(separatedBy: "&data=")[1].removingPercentEncoding!)
        questions.append(question)
        if url.hasSuffix("form=login") { return try sealed(login, loginStatus) }
        if isOver { return (Data(), 403) }
        if url.hasSuffix("form=device_list") {
            return try sealed(#"""
            {"error_code":0,"result":{"device_list":[
            {"mac":"\#(main)","nickname":"living_room","role":"master","group_status":"connected","device_ip":"192.168.0.2"},
            {"mac":"\#(other)","custom_nickname":"QsO8cm8=","role":"slave","group_status":"connected","device_ip":"192.168.0.3"},
            {"mac":"00-00-5E-00-53-A3","nickname":"garage","role":"slave","group_status":"disconnected"}]}}
            """#)
        }
        if url.hasSuffix("form=logout") { return try sealed(#"{"error_code":0}"#) }
        let everyone = question.contains(#""device_mac":"default""#)
        guard everyone || pointStatus == 200 else { return (Data(), pointStatus) }
        let tv = #"{"mac":"01","name":"VFY=","ip":"192.168.0.9","connection_type":"band5","down_speed":2100,"up_speed":"40","online":true}"#
        let phone = #"{"mac":"02","name":"Phone","connection_type":"band6","interface":"guest","down_speed":8,"up_speed":0}"#
        let gone = #"{"mac":"03","name":"R29uZQ==","online":false}"#
        return try sealed(#"{"error_code":0,"result":{"client_list":[\#(question.contains(other) ? phone : "\(tv),\(phone),\(gone)")]}}"#)
    }

    private func sealed(_ text: String, _ status: Int = 200) throws -> (Data, Int) {
        (Data(#"{"error_code":0,"data":"\#(try secret.seal(text))"}"#.utf8), status)
    }

    func visit() -> DecoVisit { DecoVisit(host: "192.168.0.3", secret: secret) { try self.send($0) } }
}

final class DecoTests: XCTestCase {
    // The expected value was computed separately, in Python.
    func testSignsLikeTheDecosPage() throws {
        let sign = try RawRSA.encryptPadded("k=1234567890123456&i=6543210987654321&h=secret&s=123456813", modulus: modulus, exponent: "010001") { 0xAA }
        XCTAssertEqual(sign, "85f24c254ffc7a53cfdb7ebbff61c420ff3fc46c8a73e3860e4fcf662005af282ec085095e05d949bf2b71fbf08e1a410b740aa5cb97f04345c0957e505d9db6"
            + "386f3f849edb5316dff2624b70150ee4cf73bfb814e7d66890238a4bfdafac9452dd577c88f8be5ae7752a173fce80c01a1af2bf83e28dda7363dc34e69ca17c")
    }

    func testListsWhoIsConnectedToWhichDeco() async throws {
        let fake = FakeDeco(), visit = fake.visit()
        try await visit.signIn(password: "x")
        let report = try await visit.report(known: ["192.168.0.9": "Television"])
        XCTAssertEqual(report.points.map(\.name), ["Living room", "Büro", "Garage"])
        XCTAssertEqual(report.points.map(\.isOnline), [true, true, false])
        // The main one names the phone as well, and nobody asks the one that is off.
        XCTAssertEqual(report.clients(at: main).map(\.name), ["Television"])
        XCTAssertEqual(report.clients(at: other).map(\.name), ["Phone"])
        XCTAssertEqual(report.clients(at: other).map(\.isGuest), [true])
        XCTAssertEqual(report.clients(at: main).map(\.connection), [.band5])
        XCTAssertEqual(report.down, 2108)
        XCTAssertEqual(report.up, 40)
        XCTAssertEqual(report.busiest?.name, "Television")
        let address = await visit.mainAddress
        XCTAssertEqual(address, "192.168.0.2")
        await visit.signOut()
        XCTAssertEqual(fake.paths.filter { $0.contains("form=login") }.count, 1)
        XCTAssertEqual(fake.paths.last, "https://192.168.0.3/cgi-bin/luci/;stok=abc/admin/system?form=logout")
        XCTAssertFalse(fake.questions.dropFirst().dropLast().contains { !$0.contains(#""operation":"read""#) })
    }

    func testShowsEachDecoAsSoonAsItAnswers() async throws {
        actor Parts {
            var counts: [Int] = []
            func add(_ part: DecoReport) { counts.append(part.clients.count) }
        }
        let fake = FakeDeco(), visit = fake.visit(), parts = Parts()
        try await visit.signIn(password: "x")
        _ = try await visit.report { await parts.add($0) }
        let counts = await parts.counts
        XCTAssertEqual(counts, [0, 1, 2])
    }

    func testListsEveryoneWhenTheDecosDoNotAnswerOneByOne() async throws {
        let fake = FakeDeco(), visit = fake.visit()
        fake.pointStatus = 500
        try await visit.signIn(password: "x")
        let report = try await visit.report()
        XCTAssertEqual(report.clients(at: nil).map(\.name), ["TV", "Phone"])
    }

    func testDoesNotSignInAgainWhenTheOwnerTookOver() async throws {
        let fake = FakeDeco(), visit = fake.visit()
        try await visit.signIn(password: "x")
        fake.isOver = true
        for _ in 0..<2 {
            do {
                _ = try await visit.report()
                XCTFail("No error")
            } catch { XCTAssertEqual(error as? DecoError, .signedOut) }
        }
        XCTAssertEqual(fake.paths.filter { $0.contains("form=login") }.count, 1)
    }

    func testTellsAWrongPasswordFromARefusal() async {
        let fake = FakeDeco()
        fake.login = #"{"error_code":-5002,"result":{"attemptsAllowed":9}}"#
        await assertFails(fake.visit(), .wrongPassword(left: 9))
        fake.loginStatus = 403
        await assertFails(fake.visit(), .refused)
    }

    private func assertFails(_ visit: DecoVisit, _ expected: DecoError, line: UInt = #line) async {
        do {
            try await visit.signIn(password: "x")
            XCTFail("No error", line: line)
        } catch { XCTAssertEqual(error as? DecoError, expected, line: line) }
    }

    func testFindsADecoWithoutAPassword() async {
        let fake = FakeDeco()
        let found = await DecoVisit.isDeco("192.168.0.3") { try fake.send($0) }
        XCTAssertTrue(found)
        let other = await DecoVisit.isDeco("192.168.0.4") { _ in (Data("<html>".utf8), 200) }
        XCTAssertFalse(other)
        XCTAssertEqual(fake.paths.count, 1)
    }

    func testTrustsHomemadeCertificatesOnlyAtHome() {
        for host in ["192.168.2.5", "10.0.0.1", "172.16.0.1", "127.0.0.1"] { XCTAssertTrue(HTTP.isPrivate(host), host) }
        for host in ["192.169.2.5", "172.32.0.1", "8.8.8.8", "example.com", "192.168.2.5.example.com", "192.168.2"] { XCTAssertFalse(HTTP.isPrivate(host), host) }
    }
}
