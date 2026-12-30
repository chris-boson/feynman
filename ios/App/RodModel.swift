import FeynmanCore
import Foundation
import Observation

/// The heating rod's past, copied from my-PV's cloud.
@MainActor @Observable
final class RodModel {
    private(set) var history = RodHistory()
    private(set) var error: String?
    private(set) var isLoading = false
    private(set) var hasToken = !SharedStore.shared.rodToken.isEmpty
    /// Counts up whenever there is something new to draw.
    private(set) var revision = 0

    /// Reading years of values would hold up the app's start.
    @ObservationIgnored private let opening = Task.detached(priority: .userInitiated) {
        try? RodStore(
            directory: .applicationSupportDirectory.appending(path: "rod-values"), seed: Bundle.main.url(forResource: "water", withExtension: "json").map(WaterSeed.load) ?? [:]
        )
    }
    @ObservationIgnored private var nextLoad = SharedStore.shared.nextRodLoad { didSet { SharedStore.shared.nextRodLoad = nextLoad } }
    @ObservationIgnored private var shown: RodSeries?

    /// Runs until its task is cancelled.
    func run() async {
        await show()
        while !Task.isCancelled {
            if hasToken, Date.now >= nextLoad || nextLoad > .now.addingTimeInterval(3600) { await load() }
            try? await Task.sleep(for: .seconds(error == nil ? 5 : 60))
        }
    }

    func settingsChanged() {
        hasToken = !SharedStore.shared.rodToken.isEmpty
        error = nil
        nextLoad = .distantPast
    }

    private func load() async {
        guard let store = await opening.value else { return }
        isLoading = true
        defer { isLoading = false }
        // my-PV answers 50 times a day, and today's values matter little.
        nextLoad = .now.addingTimeInterval(3600)
        do {
            let cloud = RodCloud(serial: try await serial(), token: SharedStore.shared.rodToken, send: Self.send)
            try await store.loadNew { try await cloud.samples($0, $1) }
            await show()
            while !(await store.isComplete) {
                try await store.loadOlder { try await cloud.samples($0, $1) }
                await show()
                try await Task.sleep(for: .seconds(1))
            }
            error = nil
        } catch {
            if Task.isCancelled { nextLoad = .distantPast } else if let pause = Self.pause(after: error) { nextLoad = .now.addingTimeInterval(pause) }
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    /// Nil keeps the usual hour, for example once the daily limit is reached.
    private static func pause(after error: Error) -> TimeInterval? {
        switch error as? RodCloudError {
        case .noSerial, .unreachable: 60
        case .wrongToken: 10 * 60
        default: nil
        }
    }

    /// The rod itself knows it, as long as the phone is at home.
    private func serial() async throws -> String {
        let shared = SharedStore.shared
        if !shared.rodSerial.isEmpty { return shared.rodSerial }
        let host = shared.hosts.heatingRod
        guard !host.isEmpty, let serial = try? await HeatingRodClient(host: host).fetchSerial() else { throw RodCloudError.noSerial }
        shared.rodSerial = serial
        return serial
    }

    private func show() async {
        guard let store = await opening.value else { return }
        let series = await store.series
        guard series != shown else { return }
        shown = series
        history = await Task.detached(priority: .userInitiated) { RodHistory(series) }.value
        revision += 1
    }

    private static var send: HTTPSend {
        #if DEBUG
        if let simulated = DebugLaunch.rodCloud { return simulated }
        #endif
        return HTTP.live
    }
}
