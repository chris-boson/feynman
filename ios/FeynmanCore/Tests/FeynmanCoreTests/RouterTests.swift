import XCTest
@testable import FeynmanCore

private let modulus = String(repeating: "ab", count: 64)
private let parameters = "var ee=\"010001\";\nvar nn=\"\(modulus)\";\nvar seq=\"382829019\";\n$.ret=0;"
private let key = "1234567890123456"

final class RouterTests: XCTestCase {
    // The expected values were computed separately, in Python.
    func testEncryptsLikeTheLoginPage() throws {
        let cipher = RouterCipher(router: try RouterKey(parameters), password: "secret", secret: SessionKey(key: key, iv: "6543210987654321"))
        let login = try cipher.seal("admin\nsecret", isLogin: true)
        XCTAssertEqual(login.data, "BYpskoGQYf7jUQRJ82x8KQ==")
        XCTAssertEqual(login.sign, "7c5f3445d311820ef678845872cc9d6137e8e433b2d16eac0b784fd17ef543e30eab171e3d9979bfdaf4f1d75f1834291438245217eb22e7c03d3499ceba4e7f"
            + "029e6a26d6e6bec0d6ce41f3d12aedfb31b3faaaec31f40a1637029314e1a6031f796c7e55ed360dbef70a73823a82321c2fbb64bd597be5822a4db743584685")
        XCTAssertEqual(try cipher.open(login.data), "admin\nsecret")
    }

    func testReadsTheKeyInBothForms() throws {
        let script = try RouterKey(parameters)
        XCTAssertEqual(script.sequence, 382_829_019)
        XCTAssertEqual(try RouterKey("{\"ee\":\"010001\",\"nn\":\"\(modulus)\",\"seq\":\"382829019\",\"ret\":0}"), script)
        XCTAssertThrowsError(try RouterKey("<html>"))
    }

    func testQuestions() {
        XCTAssertEqual(
            RouterQuestion.body([.init(kind: .one, object: "A", place: "2,1,0,0,0,0", fields: ["x", "y"]), .init(kind: .list, object: "B")]),
            "1&5\r\n[A#2,1,0,0,0,0#0,0,0,0,0,0]0,2\r\nx\r\ny\r\n[B#0,0,0,0,0,0#0,0,0,0,0,0]1,0\r\n\r\n"
        )
    }

    private func report(signal: String = "sigLevel=3\nrfInfoRsrp=-97\nrfInfoRsrq=-11", used: String = "5000000.0000", traffic: String) -> RouterReport {
        RouterReport(
            model: RouterAnswers("[0,0,0,0,0,0]0\nmodelName=TL-MR100\n[error]0\n"),
            mobile: RouterAnswers("[2,1,0,0,0,0]0\r\nconnectStatus=4\r\nnetworkType=3\r\n[2,0,0,0,0,0]1\r\ntotalStatistics=\(used)\r\n[2,1,0,0,0,0]2\r\n\(signal)\r\n[error]0\r\n"),
            hosts: RouterAnswers("""
            [1,0,0,0,0,0]0
            IPAddress=192.0.2.10
            MACAddress=00:00:5E:00:53:01
            hostName=phone
            [2,0,0,0,0,0]0
            IPAddress=192.0.2.20
            MACAddress=00:00:5E:00:53:02
            hostName=Unknown
            [3,0,0,0,0,0]0
            IPAddress=192.0.2.21
            MACAddress=00:00:5E:00:53:02
            hostName=a=b
            [error]0
            """),
            traffic: RouterAnswers(traffic),
            known: ["192.0.2.20": "Inverter"]
        )
    }

    func testReportsSignalAndDataUse() {
        let report = report(traffic: """
        [1,0,0,0,0,0]0
        macAddress=00:00:5e:00:53:01
        totalBytesRx=1000
        totalBytesTx=500
        [2,0,0,0,0,0]0
        macAddress=00:00:5E:00:53:02
        totalBytesRx=3000000
        totalBytesTx=1000000
        [3,0,0,0,0,0]0
        macAddress=00:00:5E:00:53:03
        totalBytesRx=20
        totalBytesTx=0
        [4,0,0,0,0,0]0
        macAddress=00:00:5E:00:53:04
        totalBytesRx=0
        totalBytesTx=0
        [error]0
        """)
        XCTAssertEqual(report.model, "TL-MR100")
        XCTAssertEqual(report.network, "4G")
        XCTAssertEqual(report.signal, .fair)
        XCTAssertEqual(report.quality, -11)
        XCTAssertEqual(report.used, 5_000_000)
        // Two devices behind one repeater share its address.
        XCTAssertEqual(report.devices?.map(\.names), [["Inverter", "a=b"], ["phone"], []])
        XCTAssertEqual(report.devices?.map(\.total), [4_000_000, 1500, 20])
        XCTAssertFalse(report.countsTooLittle)
    }

    func testSaysWhenItCountsNothingByDevice() {
        XCTAssertNil(report(traffic: "[error]0").devices)
        func gap(_ traffic: String?, _ counting: String?) -> RouterReport.Gap? {
            RouterReport(model: nil, mobile: nil, hosts: nil, traffic: traffic.map(RouterAnswers.init), counting: counting.map(RouterAnswers.init), known: [:]).gap
        }
        XCTAssertEqual(gap("[error]0", "[0,0,0,0,0,0]0\nenable=0\n[error]0"), .switchedOff)
        XCTAssertEqual(gap("[error]0", "[0,0,0,0,0,0]0\nenable=1\n[error]0"), .empty)
        XCTAssertEqual(gap("[error]0", nil), .empty)
        XCTAssertEqual(gap(nil, nil), .unanswered)
        XCTAssertNil(report(traffic: "[1,0,0,0,0,0]0\nmacAddress=00:00:5E:00:53:01\ntotalBytesRx=1000\ntotalBytesTx=0\n[error]0").gap)
        let low = report(traffic: "[1,0,0,0,0,0]0\nmacAddress=00:00:5E:00:53:01\ntotalBytesRx=1000\ntotalBytesTx=0\n[error]0")
        XCTAssertTrue(low.countsTooLittle)
    }

    func testNoticesWhenItOnlySeesTheAccessPoints() {
        func traffic(_ first: Int, _ second: Int) -> String {
            "[1,0,0,0,0,0]0\nmacAddress=00:00:5E:00:53:01\ntotalBytesRx=\(first)\ntotalBytesTx=0\n"
                + "[2,0,0,0,0,0]0\nmacAddress=00:00:5E:00:53:02\ntotalBytesRx=\(second)\ntotalBytesTx=0\n[error]0"
        }
        func report(_ first: Int, _ second: Int) -> RouterReport {
            let hosts = "[1,0,0,0,0,0]0\nMACAddress=00:00:5E:00:53:01\nhostName=Deco-X\n[2,0,0,0,0,0]0\nMACAddress=00:00:5E:00:53:02\nhostName=phone\n[error]0"
            return RouterReport(model: nil, mobile: nil, hosts: RouterAnswers(hosts), traffic: RouterAnswers(traffic(first, second)), known: [:])
        }
        XCTAssertTrue(report(900, 100).seesAccessPoints)
        XCTAssertFalse(report(100, 900).seesAccessPoints)
        XCTAssertFalse(RouterReport().seesAccessPoints)
    }

    func testZeroIsNoSignalValue() {
        let report = report(signal: "sigLevel=0\nrfInfoRsrp=0\nrfInfoRsrq=0", traffic: "")
        XCTAssertNil(report.signal)
        XCTAssertNil(report.quality)
    }
}

final class RouterClientTests: XCTestCase {
    private func router(
        busy: String = "var isLogined=0;\nvar isBusy=0;\n$.ret=0;", login: String = "$.ret=0;",
        pages: [String] = ["<html>", "<script>var token=\"abc\";</script>"]
    ) -> (FakeDevice, RouterClient) {
        let fake = FakeDevice([
            "/cgi/getBusy": [(200, busy)], "/cgi/getParm": [(200, parameters)], "/cgi/login": [(200, login)],
            "/": pages.map { (200, $0) }, "/cgi_gdpr": [(403, "")],
        ])
        return (fake, RouterClient(host: "router", send: fake.send))
    }

    private func assertFails(_ client: RouterClient, _ expected: RouterError, triesAnyway: Bool = false, line: UInt = #line) async {
        do {
            _ = try await client.report(password: "x", triesAnyway: triesAnyway)
            XCTFail("No error", line: line)
        } catch {
            XCTAssertEqual(error as? RouterError, expected, line: line)
        }
    }

    func testStaysOutWhileSomeoneIsSignedIn() async {
        let (fake, client) = router(busy: "var isLogined=1;\nvar isBusy=0;\n$.ret=0;")
        await assertFails(client, .someoneSignedIn)
        XCTAssertEqual(fake.count("/cgi/login"), 0)
    }

    func testStaysOutWhenItCanNotTell() async {
        let (fake, client) = router(busy: "<html>")
        await assertFails(client, .failed(.visitors, .unexpectedResponse))
        XCTAssertEqual(fake.count("/cgi/login"), 0)
    }

    func testTriesAPasswordOnlyOnce() async {
        let (fake, client) = router(login: "$.ret=71233;\nvar currAuthTimes=2;\nvar currForbidTime=0;")
        await assertFails(client, .wrongPassword(attempts: 2))
        XCTAssertEqual(fake.count("/cgi/login"), 1)
        XCTAssertEqual(fake.count("/cgi_gdpr"), 0)
    }

    func testAsksBeforeItAddsToEarlierAttempts() async {
        let (fake, client) = router(login: "$.ret=5;", pages: ["var currAuthTimes=1;"])
        await assertFails(client, .earlierAttempts(1))
        XCTAssertEqual(fake.count("/cgi/login"), 0)
        await assertFails(client, .refused(5), triesAnyway: true)
        let (other, blocked) = router(pages: ["var currAuthTimes=4;"])
        await assertFails(blocked, .earlierAttempts(4), triesAnyway: true)
        XCTAssertEqual(other.count("/cgi/login"), 0)
    }

    func testSaysWhereItFailedAndSignsOut() async {
        let (fake, client) = router()
        await assertFails(client, .failed(.answers, .http(403)))
        // Five questions and the sign-out.
        XCTAssertEqual(fake.count("/cgi_gdpr"), 6)
        XCTAssertEqual(fake.requests.last?.value(forHTTPHeaderField: "TokenID"), "abc")
        XCTAssertFalse(fake.requests.contains { $0.url!.absoluteString.contains("admin") })
    }

    func testSignsOutWithoutAToken() async {
        let (fake, client) = router(pages: ["nothing"])
        await assertFails(client, .failed(.token, .unexpectedResponse))
        XCTAssertEqual(fake.count("/cgi_gdpr"), 1)
    }

    func testDoesNotTryARefusedPasswordAgainUntilItChanges() throws {
        let suite = "router-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SharedStore(defaults: defaults)
        XCTAssertFalse(store.routerRefusedPassword)
        store.routerRefusedPassword = true
        XCTAssertTrue(store.routerRefusedPassword)
        let report = Reading(state: RouterReport(used: 5), at: Date(timeIntervalSince1970: 1))
        store.lastRouter = report
        XCTAssertEqual(store.lastRouter, report)
    }
}
