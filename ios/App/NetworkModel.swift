import FeynmanCore
import Foundation
import Observation

/// Which devices answer. Asks only while someone looks at it.
@MainActor @Observable
final class NetworkModel {
    enum Place: String, CaseIterable {
        case router, internet, inverter, rod, blinds, air

        var name: String {
            switch self {
            case .router: "Router"
            case .internet: "Internet"
            case .inverter: "Inverter"
            case .rod: "Heating rod"
            case .blinds: "Blinds hub"
            case .air: "Air monitor"
            }
        }

        var isDevice: Bool { self != .router && self != .internet }
    }

    private(set) var places: [Place] = []
    private(set) var samples: [Place: ProbeSamples] = [:]
    private(set) var lastAnswers: [String: Date] = [:]
    private(set) var moves: [String: Date] = [:]
    private(set) var hasWiFi = true

    @ObservationIgnored private let store = SharedStore.shared
    @ObservationIgnored private var addresses: [Place: String] = [:]

    var devices: [Place] { places.filter(\.isDevice) }

    var diagnosis: NetworkDiagnosis {
        NetworkDiagnosis(
            devices: devices.map { ($0.name, samples[$0]?.isAnswering) },
            // Without an address to ask, it can't be the culprit.
            router: places.contains(.router) ? samples[.router]?.isAnswering : true,
            internet: samples[.internet]?.isAnswering
        )
    }

    /// Runs until its task is cancelled.
    /// - Parameter hosts: read again each time, because a device can move.
    func run(hosts: () -> DeviceHosts) async {
        samples = [:]
        lastAnswers = store.lastAnswers
        var round = 0
        while !Task.isCancelled {
            update(hosts())
            await ask(withInternet: round < 3 || round % 3 == 0)
            // The first few come quickly, so that it is soon clear who doesn't answer.
            try? await Task.sleep(for: .seconds(round < 2 ? 0.3 : 5))
            round += 1
        }
    }

    private func update(_ hosts: DeviceHosts) {
        let router = store.routerHost.isEmpty ? HomeNetworkSearch.router(near: hosts.inverter) ?? "" : store.routerHost
        let new: [Place: String] = [.router: router, .inverter: hosts.inverter, .rod: hosts.heatingRod, .blinds: hosts.blinds, .air: store.airHost]
            .filter { !$0.value.isEmpty }
        for place in Place.allCases where new[place] != addresses[place] { samples[place] = nil }
        addresses = new
        places = Place.allCases.filter { $0 == .internet || new[$0] != nil }
        moves = store.moves
    }

    private func ask(withInternet: Bool) async {
        let targets = addresses.compactMapValues { Probe.Target($0) }
        let hasWiFi = await Self.hasWiFi()
        let times = await withTaskGroup(of: (Place, Double?).self) { group in
            for (place, target) in targets {
                group.addTask { (place, await Probe.time(target, countsRefusal: place == .router)) }
            }
            if withInternet, hasWiFi { group.addTask { (.internet, await Self.internetTime()) } }
            var times: [Place: Double?] = [:]
            for await (place, time) in group { times.updateValue(time, forKey: place) }
            return times
        }
        // An attempt that was cut short says nothing.
        guard !Task.isCancelled else { return }
        self.hasWiFi = hasWiFi
        if !hasWiFi { samples[.internet] = nil }
        for (place, time) in times {
            samples[place, default: ProbeSamples()].add(time)
            if time != nil { lastAnswers[place.rawValue] = .now }
        }
        store.lastAnswers = lastAnswers
    }

    private nonisolated static func internetTime() async -> Double? {
        #if targetEnvironment(simulator)
        let onlyWiFi = false
        #else
        let onlyWiFi = true
        #endif
        // By name and by address, so that one company's trouble isn't taken for an outage.
        for address in internet {
            guard let target = Probe.Target(address, port: 443) else { continue }
            if let time = await Probe.time(target, onlyWiFi: onlyWiFi) { return time }
        }
        return nil
    }

    private nonisolated static var internet: [String] {
        #if DEBUG
        if let simulated = DebugLaunch.internetHost { return [simulated] }
        #endif
        return ["www.apple.com", "1.1.1.1"]
    }

    private nonisolated static func hasWiFi() async -> Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return await Probe.hasWiFi()
        #endif
    }
}
