import FeynmanCore
import Foundation
import Observation

/// Copies finished days to the owner's Google Drive while the app is open.
@MainActor @Observable
final class BackupModel {
    private(set) var last: Date?
    private(set) var error: String?

    @ObservationIgnored private let backup = try? Backup(directory: .applicationSupportDirectory.appending(path: "backup"))

    /// Runs until its task is cancelled.
    func run(_ home: HomeModel) async {
        last = await backup?.last
        while !Task.isCancelled {
            let target = SharedStore.shared.backup
            if let backup, target.isConfigured {
                do {
                    // The first ones first, because nothing else keeps a copy of them.
                    let parts: [() async throws -> Void] = [
                        { try await backup.run(home.oil.log, to: target) },
                        { try await backup.run(home.boiler.log, to: target) },
                        { if let log = home.router.log { try await backup.run(log, to: target) } },
                        { try await home.history.send(to: target, with: backup) },
                        { try await home.weather.send(to: target, with: backup) },
                        { try await home.rodHistory.send(to: target, with: backup) },
                    ]
                    // One that fails doesn't keep the others from being sent.
                    var failure: Error?
                    for part in parts {
                        try Task.checkCancellation()
                        do { try await part() } catch { failure = failure ?? error }
                    }
                    if let failure { throw failure }
                    error = nil
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
                last = await backup.last
            }
            // Often enough to follow a new address or the history that is still loading.
            try? await Task.sleep(for: .seconds(error == nil ? 60 : 600))
        }
    }
}
