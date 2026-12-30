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
    func run(_ history: HistoryModel, _ oil: OilModel) async {
        last = await backup?.last
        while !Task.isCancelled {
            let target = SharedStore.shared.backup
            if let backup, target.isConfigured {
                do {
                    // The oil first, because nothing else keeps a copy of it.
                    var oilError: Error?
                    do { try await backup.run(oil.log, to: target) } catch { oilError = error }
                    try await history.send(to: target, with: backup)
                    if let oilError { throw oilError }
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
