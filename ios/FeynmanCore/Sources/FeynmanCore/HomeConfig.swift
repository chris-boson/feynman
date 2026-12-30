import Foundation

/// The device part of the web version's `feynman.config.json`.
public struct HomeConfig: Decodable {
    private struct Device: Decodable {
        let host: String?
        let password: String?
    }

    private let devices: [String: Device]
    /// Only for the app; the web version has no use for them.
    public let prices: EnergyPrices?
    public let viessmannClient: String?

    public var hosts: DeviceHosts {
        DeviceHosts(
            inverter: devices["kostal"]?.host ?? "",
            password: devices["kostal"]?.password ?? "",
            heatingRod: devices["mypv"]?.host ?? "",
            blinds: devices["warema"]?.host ?? ""
        )
    }

    /// The copy in the app, if this build has one. It is git-ignored.
    public static func bundled(in bundle: Bundle = .main) -> HomeConfig? {
        guard let url = bundle.url(forResource: "feynman.config", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(HomeConfig.self, from: data)
    }
}
