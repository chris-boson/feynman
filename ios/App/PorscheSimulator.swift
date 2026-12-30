#if DEBUG
import FeynmanCore
import Foundation

/// Porsche's sign-in and a made-up car, with a captcha and the passkey page.
actor PorscheSimulator {
    static let shared = PorscheSimulator()
    private var target = 50

    func answer(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(for: .milliseconds(400))
        let url = request.url!, body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        func reply(_ status: Int, _ text: String = "{}", to location: String? = nil) -> (Data, HTTPURLResponse) {
            let headers = location.map { ["Location": $0] }
            return (Data(text.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
        func page(_ json: String) -> String { "<script>atob(\"\(Data(json.utf8).base64EncodedString())\")</script>" }
        let isPost = request.httpMethod == "POST"
        switch url.path {
        case "/authorize": return reply(302, to: "/u/login/identifier?state=s")
        case "/u/login/identifier":
            guard !body.contains("captcha=") else { return body.contains("captcha=abc") ? reply(302, to: "/u/login/password?state=s") : reply(400) }
            let picture = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="150" height="50"><text x="40" y="34" font-size="28">abc</text></svg>"#.utf8)
            return reply(400, page(#"{"screen":{"captcha":{"image":"data:image/svg+xml;base64,\#(picture.base64EncodedString())"}}}"#))
        case "/u/login/password": return body.contains("password=wrong") ? reply(400) : reply(302, to: "/authorize/resume?state=s")
        case "/authorize/resume": return reply(302, to: "/u/passkey-enrollment?state=s")
        case "/u/passkey-enrollment":
            return isPost ? reply(302, to: "https://security.porsche.com/callback?code=c") : reply(200, page(#"{"transaction":{"state":"t"}}"#))
        case "/oauth/token": return reply(200, #"{"access_token":"a","refresh_token":"r","expires_in":3600}"#)
        case "/app/connect/v1/vehicles": return reply(200, #"[{"vin":"TEST","modelType":{"engine":"BEV"}}]"#)
        case "/app/connect/v1/vehicles/TEST/commands":
            let sent = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            target = (sent?["payload"] as? [String: Any])?["targetSoc"] as? Int ?? target
            return reply(200, #"{"status":{"id":"1","result":"ACCEPTED"}}"#)
        case "/app/connect/v1/vehicles/TEST/commands/1": return reply(200, #"{"status":{"id":"1","result":"PERFORMED"}}"#)
        case "/app/connect/v1/vehicles/TEST":
            let reported = Date.now.addingTimeInterval(-7200).ISO8601Format()
            return reply(200, """
            {"measurements":[
            {"key":"BATTERY_LEVEL","value":{"percent":48}},{"key":"E_RANGE","value":{"kilometers":205}},
            {"key":"CHARGING_SUMMARY","value":{"status":"CHARGING_PAUSED","mode":"CYCLIC_DEPARTURE","targetSoC":\(target)}},
            {"key":"CHARGING_SETTINGS","value":{"targetSoc":\(target)}},{"key":"GLOBAL_TIMESTAMP","value":{"timestamp":"\(reported)"}}]}
            """)
        default: return reply(404)
        }
    }
}
#endif
