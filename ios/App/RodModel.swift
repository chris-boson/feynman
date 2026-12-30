import FeynmanCore
import Foundation
import Observation

/// The heating rod's past.
@MainActor @Observable
final class RodModel {
    private(set) var history = RodHistory()
    /// Until then the values are my-PV's own, later ones are only what this iPhone read at home.
    private(set) var measuredUntil: LocalDay?
    /// Counts up whenever there is something new to draw.
    private(set) var revision = 0

    /// Reading years of values would hold up the app's start.
    @ObservationIgnored private let opening = Task.detached(priority: .userInitiated) {
        try? RodStore(directory: .applicationSupportDirectory.appending(path: "rod-values"), measured: RodModel.measured)
    }
    @ObservationIgnored private var shown: RodSeries?

    private nonisolated static var measured: [Int: RodSample] {
        #if DEBUG
        if let simulated = DebugLaunch.rodValues { return simulated }
        #endif
        return Bundle.main.url(forResource: "water", withExtension: "json").map(WaterSeed.load) ?? [:]
    }

    /// Runs until its task is cancelled.
    func run() async {
        guard let store = await opening.value else { return }
        measuredUntil = store.measured.lastDay
        while !Task.isCancelled {
            try? await store.add(SharedStore.shared.rodReadings)
            await show(await store.series)
            try? await Task.sleep(for: .seconds(60))
        }
    }

    func send(to target: BackupTarget, with backup: Backup) async throws {
        guard let store = await opening.value else { return }
        try await backup.run(store.measured, to: target)
    }

    private func show(_ series: RodSeries) async {
        guard series != shown else { return }
        shown = series
        history = await Task.detached(priority: .userInitiated) { RodHistory(series) }.value
        revision += 1
    }
}
