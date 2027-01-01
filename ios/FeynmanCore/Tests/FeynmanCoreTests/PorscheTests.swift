import XCTest
@testable import FeynmanCore

/// Answers from a list, and remembers what was asked.
private actor FakePorsche {
    struct Answer {
        var status = 200
        var body = "{}"
        var location: String?
    }

    private(set) var requests: [URLRequest] = []
    private var answers: [Answer]

    init(_ answers: [Answer]) { self.answers = answers }

    func answer(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !answers.isEmpty else { throw URLError(.badServerResponse) }
        let next = answers.removeFirst()
        let headers = next.location.map { ["Location": $0] }
        return (Data(next.body.utf8), HTTPURLResponse(url: request.url!, statusCode: next.status, httpVersion: nil, headerFields: headers)!)
    }

    var paths: [String] { requests.map { "\($0.httpMethod ?? "GET") \($0.url!.path)" } }
    func body(_ index: Int) -> String { String(decoding: requests[index].httpBody ?? Data(), as: UTF8.self) }
    nonisolated var send: PorscheSend { { try await self.answer($0) } }
}

private func page(_ json: String) -> String { "<html><script>JSON.parse(atob(\"\(Data(json.utf8).base64EncodedString())\"))</script></html>" }
private let noSleep: @Sendable (Duration) async throws -> Void = { _ in }
private let tokens = FakePorsche.Answer(body: #"{"access_token":"access-1","refresh_token":"refresh-1","expires_in":3600}"#)
private let toCallback = FakePorsche.Answer(status: 302, location: "https://security.porsche.com/auth/en-GB/app/callback?code=the-code&state=x")
private let toIdentifier = FakePorsche.Answer(status: 302, location: "/u/login/identifier?state=abc")
private let toPassword = FakePorsche.Answer(status: 302, location: "/u/login/password?state=abc")
private let toResume = FakePorsche.Answer(status: 302, location: "/authorize/resume?state=abc")

final class PorscheLoginTests: XCTestCase {
    private func start(_ porsche: FakePorsche) async throws -> (PorscheLogin, PorscheLogin.Step) {
        let login = PorscheLogin(send: porsche.send, sleep: noSleep)
        return (login, try await login.start(email: " a+b@example.invalid ", password: "p&w=1"))
    }

    private func assertFails(_ answers: [FakePorsche.Answer], _ expected: PorscheError, requests: Int) async {
        let porsche = FakePorsche(answers)
        do {
            _ = try await start(porsche)
            XCTFail("Should fail with \(expected)")
        } catch { XCTAssertEqual(error as? PorscheError, expected) }
        let count = await porsche.requests.count
        XCTAssertEqual(count, requests)
    }

    func testSignsInLikeABrowser() async throws {
        let porsche = FakePorsche([toIdentifier, toPassword, toResume, toCallback, tokens])
        guard case .done(let token) = try await start(porsche).1 else { return XCTFail("Not done") }
        XCTAssertEqual(token.refresh, "refresh-1")
        let paths = await porsche.paths
        // The callback belongs to Porsche's own app and is never asked for.
        XCTAssertEqual(paths, ["GET /authorize", "POST /u/login/identifier", "POST /u/login/password", "GET /authorize/resume", "POST /oauth/token"])
        let password = await porsche.body(2), exchange = await porsche.body(4)
        XCTAssertTrue(password.contains("username=a%2Bb%40example.invalid"))
        XCTAssertTrue(password.contains("password=p%26w%3D1"))
        XCTAssertTrue(exchange.contains("code=the-code"))
    }

    func testAsksForTheCaptchaOnce() async throws {
        let picture = FakePorsche.Answer(status: 400, body: page(#"{"screen":{"captcha":{"image":"data:image/svg+xml;base64,PHN2Zy8+"}}}"#))
        let porsche = FakePorsche([toIdentifier, picture, toPassword, toResume, toCallback, tokens])
        let (login, step) = try await start(porsche)
        XCTAssertEqual(step, .captcha("data:image/svg+xml;base64,PHN2Zy8+"))
        guard case .done = try await login.answer(captcha: " xyz ") else { return XCTFail("Not done") }
        let answer = await porsche.body(2)
        XCTAssertTrue(answer.contains("captcha=xyz"))

        let wrong = FakePorsche([toIdentifier, picture, picture])
        let second = try await start(wrong).0
        do {
            _ = try await second.answer(captcha: "xyz")
            XCTFail("Should fail")
        } catch { XCTAssertEqual(error as? PorscheError, .wrongCaptcha) }
    }

    func testSkipsThePasskeyOnlyWhenTold() async throws {
        let offer = FakePorsche.Answer(body: page(#"{"transaction":{"state":"t"},"untrustedData":{"submittedFormData":{"kept":1,"flag":true}}}"#))
        let toOffer = FakePorsche.Answer(status: 302, location: "/u/passkey-enrollment?state=abc")
        let porsche = FakePorsche([toIdentifier, toPassword, toResume, toOffer, offer, toCallback, tokens])
        let (login, step) = try await start(porsche)
        XCTAssertEqual(step, .passkey)
        let before = await porsche.requests.count
        XCTAssertEqual(before, 5)
        guard case .done = try await login.skipPasskey() else { return XCTFail("Not done") }
        let form = await porsche.body(5)
        XCTAssertEqual(form, "action=abort-passkey-enrollment&acul-sdk=%40auth0%2Fauth0-acul-js%401.2.0&flag=true&kept=1&state=t")
    }

    func testStopsAtEveryObstacleWithoutTryingAgain() async {
        await assertFails([toIdentifier, toPassword, .init(status: 400)], .wrongCredentials, requests: 3)
        await assertFails([toIdentifier, .init(status: 401)], .wrongCredentials, requests: 2)
        await assertFails([toIdentifier, .init(status: 423)], .accountLocked, requests: 2)
        await assertFails([.init(status: 403)], .loginChanged, requests: 1)
        await assertFails([toIdentifier, toPassword, .init(status: 302, location: "https://example.invalid/")], .loginChanged, requests: 3)
        await assertFails([.init(status: 429)], .tooManyRequests, requests: 1)
        await assertFails([], .unreachable, requests: 1)
    }

    func testRefusesAPictureThatCouldBreakOutOfItsPage() {
        XCTAssertNil(PorscheLogin.captchaImage(Data(page(#"{"screen":{"captcha":{"image":"data:image/svg+xml,\"><script>"}}}"#).utf8)))
        XCTAssertNil(PorscheLogin.captchaImage(Data(page(#"{"screen":{"captcha":{"image":"https://example.invalid/a.png"}}}"#).utf8)))
    }
}

final class PorscheClientTests: XCTestCase {
    private let cars = FakePorsche.Answer(body: #"[{"vin":"OTHER","modelType":{"engine":"ICE"}},{"vin":"TESTCAR","modelType":{"engine":"BEV"}}]"#)
    private let overview = FakePorsche.Answer(body: """
    {"measurements":[
    {"key":"BATTERY_LEVEL","status":{"isEnabled":true},"value":{"percent":64}},
    {"key":"E_RANGE","status":{"isEnabled":true},"value":{"kilometers":251}},
    {"key":"CHARGING_SUMMARY","status":{"isEnabled":true},"value":{"status":"CHARGING_PAUSED","mode":"CYCLIC_DEPARTURE","targetSoC":55}},
    {"key":"CHARGING_RATE","status":{"isEnabled":true},"value":{"chargingPower":0,"chargingPowerkW":4.1}},
    {"key":"CHARGING_SETTINGS","status":{"isEnabled":true},"value":{"targetSoc":50}},
    {"key":"CHARGING_PROFILES","status":{"isEnabled":false}},
    {"key":"GLOBAL_TIMESTAMP","status":{"isEnabled":true},"value":{"timestamp":"2026-11-15T13:02:11Z"}}]}
    """)

    private final class Kept: @unchecked Sendable { var tokens: [String] = [] }
    private let kept = Kept()

    private func client(_ porsche: FakePorsche) -> PorscheClient {
        let kept = kept
        return PorscheClient(refreshToken: "refresh-0", send: porsche.send, sleep: noSleep) { kept.tokens.append($0) }
    }

    func testReadsTheStoredCopyWithoutWakingTheCar() async throws {
        let porsche = FakePorsche([tokens, cars, overview, overview])
        let client = client(porsche)
        let car = try await client.car()
        XCTAssertEqual(car.batteryPercent, 64)
        XCTAssertEqual(car.rangeKm, 251)
        XCTAssertEqual(car.targetPercent, 55)
        XCTAssertEqual(car.chargingKW, 4.1)
        XCTAssertEqual(car.plug, .waiting)
        XCTAssertTrue(car.hasSchedule)
        XCTAssertTrue(car.canChangeTarget)
        XCTAssertEqual(car.reportedAt, Date(timeIntervalSince1970: 1_794_747_731))
        _ = try await client.car()
        let requests = await porsche.requests, paths = await porsche.paths
        XCTAssertEqual(paths, ["POST /oauth/token", "GET /app/connect/v1/vehicles", "GET /app/connect/v1/vehicles/TESTCAR", "GET /app/connect/v1/vehicles/TESTCAR"])
        XCTAssertFalse(requests.contains { $0.url!.absoluteString.contains("wakeUp") })
        XCTAssertEqual(requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer access-1")
        XCTAssertEqual(kept.tokens, ["refresh-1"])
    }

    func testAMissingValueDoesNotHideTheOthers() {
        let car = CarState(overview: ["measurements": [["key": "BATTERY_LEVEL", "value": ["percent": 40]], ["key": "CHARGING_SUMMARY", "value": ["status": "SOMETHING_NEW"]]]])
        XCTAssertEqual(car.batteryPercent, 40)
        XCTAssertNil(car.targetPercent)
        XCTAssertEqual(car.plug, .unknown)
        XCTAssertFalse(car.canChangeTarget)
    }

    func testRenewsAnExpiredTokenOnce() async throws {
        let porsche = FakePorsche([tokens, .init(status: 401), tokens, cars, overview])
        _ = try await client(porsche).car()
        let rejected = FakePorsche([tokens, .init(status: 401), .init(status: 400)])
        do {
            _ = try await client(rejected).car()
            XCTFail("Should fail")
        } catch { XCTAssertEqual(error as? PorscheError, .signedOut) }
    }

    func testChangesTheTargetAndWaitsForTheCar() async throws {
        func command(_ result: String) -> FakePorsche.Answer { .init(body: #"{"status":{"id":"c1","result":"\#(result)"}}"#) }
        let porsche = FakePorsche([tokens, cars, command("ACCEPTED"), command("ACCEPTED"), command("PERFORMED")])
        try await client(porsche).perform(.target(55))
        let paths = await porsche.paths, body = await porsche.requests[2].httpBody!
        XCTAssertEqual(paths.suffix(3), ["POST /app/connect/v1/vehicles/TESTCAR/commands", "GET /app/connect/v1/vehicles/TESTCAR/commands/c1", "GET /app/connect/v1/vehicles/TESTCAR/commands/c1"])
        let sent = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        XCTAssertEqual(sent["key"] as? String, "CHARGING_SETTINGS_EDIT")
        XCTAssertEqual((sent["payload"] as? [String: Any])?["targetSoc"] as? Int, 55)

        for (answers, expected) in [([command("ERROR")], PorscheError.refused), ([command("ACCEPTED"), .init(status: 500)], .unconfirmed)] {
            do {
                try await client(FakePorsche([tokens, cars] + answers)).perform(.target(55))
                XCTFail("Should fail")
            } catch { XCTAssertEqual(error as? PorscheError, expected) }
        }
    }

    func testReadsWhatTheCarOffersAndHowItIs() {
        let car = CarState(overview: [
            "measurements": [
                ["key": "HVAC_SUMMARY", "value": ["status": "HEATING", "targetTemperature": 294.15, "remainingTime": 12]],
                ["key": "LOCK_STATE_VEHICLE", "value": ["isLocked": false]],
                ["key": "OPEN_STATE_LID_REAR", "value": ["isOpen": true]], ["key": "OPEN_STATE_LID_FRONT", "value": ["isOpen": false]],
                ["key": "TIRE_PRESSURE_REAR_LEFT", "value": ["actualPressureBar": 2.5, "differenceBar": -0.4]],
                ["key": "MILEAGE", "value": ["kilometers": 12345]], ["key": "CHARGING_SUMMARY", "value": ["mode": "DIRECT"]],
            ],
            "commands": [
                ["key": "REMOTE_CLIMATIZER_START", "status": ["isEnabled": true], "metadata": ["minTemperature": 288.65, "maxTemperature": 299.15]],
                ["key": "LOCK", "isEnabled": true], ["key": "HONK_FLASH", "status": ["isEnabled": false]],
            ],
        ])
        XCTAssertTrue(car.isClimateOn)
        XCTAssertEqual(car.climateTargetC ?? 0, 21, accuracy: 0.01)
        XCTAssertEqual(car.climateMinutesLeft, 12)
        XCTAssertEqual(car.climateRange, 16...26)
        XCTAssertEqual(car.isLocked, false)
        XCTAssertEqual(car.openParts, ["tailgate"])
        XCTAssertEqual(car.tires?.map(\.name), ["Rear left"])
        XCTAssertEqual(car.tires?.first?.isOff, true)
        XCTAssertEqual(car.odometerKm, 12345)
        XCTAssertTrue(car.chargesDirectly)
        XCTAssertTrue(car.offers(.climateOn(celsius: 21)))
        XCTAssertTrue(car.offers(.lock))
        XCTAssertFalse(car.offers(.flash))
        XCTAssertFalse(car.offers(.chargeNow))
        XCTAssertEqual(CarState(overview: [:]).offers, [])
        XCTAssertNil(CarState(overview: [:]).openParts)
    }

    func testAsksForTheCommandsWithoutSendingOne() async throws {
        let porsche = FakePorsche([tokens, cars, overview])
        _ = try await client(porsche).car()
        let query = await porsche.requests[2].url!.query!
        XCTAssertTrue(query.contains("cf=REMOTE_CLIMATIZER_START"))
        XCTAssertFalse(query.contains("GPS"))
    }

    func testSendsEachCommandInPorschesForm() async throws {
        func sent(_ command: CarCommand) async throws -> (key: String?, payload: [String: Any]?) {
            let porsche = FakePorsche([tokens, cars, .init(body: #"{"status":{"id":"c1","result":"PERFORMED"}}"#)])
            try await client(porsche).perform(command)
            let body = try JSONSerialization.jsonObject(with: await porsche.requests[2].httpBody!) as? [String: Any]
            return (body?["key"] as? String, body?["payload"] as? [String: Any])
        }
        let warm = try await sent(.climateOn(celsius: 21))
        XCTAssertEqual(warm.key, "REMOTE_CLIMATIZER_START")
        XCTAssertEqual(warm.payload?["targetTemperature"] as? Double ?? 0, 294.15, accuracy: 0.001)
        XCTAssertEqual((warm.payload?["climateZonesEnabled"] as? [String: Bool])?["frontLeft"], false)
        let stop = try await sent(.climateOff)
        XCTAssertEqual(stop.key, "REMOTE_CLIMATIZER_STOP")
        XCTAssertEqual(stop.payload?.count, 0)
        let flash = try await sent(.flash)
        XCTAssertEqual(flash.payload?["mode"] as? String, "FLASH")
        for (command, key) in [(CarCommand.chargeNow, "DIRECT_CHARGING_START"), (.followSchedule, "DIRECT_CHARGING_STOP"), (.lock, "LOCK")] {
            let result = try await sent(command)
            XCTAssertEqual(result.key, key)
            XCTAssertTrue(result.payload?["spin"] is NSNull)
        }
        for command in [CarCommand.target(55), .climateOn(celsius: 21), .climateOff, .chargeNow, .followSchedule, .lock, .flash] {
            XCTAssertTrue(CarCommand.keys.contains(command.key))
        }
    }

    func testNeverSendsATargetTheCarWouldNotAccept() async {
        let porsche = FakePorsche([tokens, cars])
        for target in [0, 20, 101] {
            do {
                try await client(porsche).perform(.target(target))
                XCTFail("Should fail")
            } catch { XCTAssertEqual(error as? PorscheError, .refused) }
        }
        do {
            try await client(porsche).perform(.climateOn(celsius: 60))
            XCTFail("Should fail")
        } catch { XCTAssertEqual(error as? PorscheError, .refused) }
        let count = await porsche.requests.count
        XCTAssertEqual(count, 0)
    }
}
