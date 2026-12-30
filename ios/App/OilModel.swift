import FeynmanCore
import Foundation
import Observation

/// The owner's oil log and what follows from it.
@MainActor @Observable
final class OilModel {
    private(set) var log = OilLog()
    private(set) var history = OilHistory()
    private(set) var error: String?
    /// Counts up whenever there is something new to draw.
    private(set) var revision = 0

    @ObservationIgnored private let file = OilFile(.applicationSupportDirectory.appending(path: "oil.json"))
    /// Without this, an unreadable log would be replaced by an empty one.
    @ObservationIgnored private var canSave = false
    @ObservationIgnored private var water = RodHistory()

    init() {
        #if DEBUG
        if let log = DebugLaunch.oilLog {
            show(log)
            return
        }
        #endif
        do {
            if let log = try file.load() {
                show(log)
            } else if let bundled = Bundle.main.url(forResource: "oil", withExtension: "json"), let log = try OilFile(bundled).load() {
                try file.save(log)
                show(log)
            }
            canSave = true
        } catch {
            self.error = "The oil readings on this iPhone can't be read, so nothing can be changed. \(error.localizedDescription)"
        }
    }

    /// The burner's hours tell on which days the oil was used.
    func spread(by water: RodHistory) {
        self.water = water
        show(log)
    }

    /// Returns false if it couldn't be stored; then nothing has changed.
    func save(_ entry: OilEntry) -> Bool { change { $0.save(entry) } }
    func delete(_ id: String) -> Bool { change { $0.delete(id) } }

    private func change(_ edit: (inout OilLog) -> Void) -> Bool {
        guard canSave else { return false }
        var new = log
        edit(&new)
        do {
            try file.save(new)
            show(new)
            error = nil
            return true
        } catch {
            self.error = "The change couldn't be stored. \(error.localizedDescription)"
            return false
        }
    }

    private func show(_ log: OilLog) {
        self.log = log
        history = OilHistory(log.entries, water: water)
        revision += 1
    }
}
