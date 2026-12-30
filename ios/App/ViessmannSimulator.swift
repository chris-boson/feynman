#if DEBUG
import Foundation

/// A boiler that takes half a minute to report a change.
actor ViessmannSimulator {
    static let shared = ViessmannSimulator()
    private var mode = "heating"
    private var next: (mode: String, at: Date)?

    func answer(_ request: URLRequest) async throws -> (Data, Int) {
        try await Task.sleep(for: .milliseconds(400))
        if let next, next.at <= .now {
            mode = next.mode
            self.next = nil
        }
        let path = request.url!.path
        if path.hasSuffix("/token") { return (Data(#"{"access_token":"a","refresh_token":"r","expires_in":3600}"#.utf8), 200) }
        if path.hasSuffix("/installations") { return (Data(#"{"data":[{"id":1,"gateways":[{"serial":"0"}]}]}"#.utf8), 200) }
        if request.httpMethod == "POST" {
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            next = (body.contains("standby") ? "standby" : "heating", .now.addingTimeInterval(25))
            return (Data("{}".utf8), 200)
        }
        let command = request.url!.absoluteString + "/heating.circuits.0.operating.modes.active/commands/setMode"
        return (Data("""
        {"data":[{"feature":"heating.burners.0.statistics","properties":{"hours":{"value":1234.5},"starts":{"value":678}}},
        {"feature":"heating.boiler.sensors.temperature.main","properties":{"value":{"value":\(mode == "standby" ? 31.5 : 62)}}},
        {"feature":"heating.circuits.0.operating.modes.active","properties":{"value":{"value":"\(mode)"}},
        "commands":{"setMode":{"uri":"\(command)","isExecutable":true,"params":{"mode":{"constraints":{"enum":["forcedNormal","forcedReduced","heating","standby"]}}}}}}]}
        """.utf8), 200)
    }
}
#endif
