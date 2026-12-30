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
    func run(_ history: HistoryModel) async {
        last = await backup?.last
        while !Task.isCancelled {
            let target = SharedStore.shared.backup
            if let backup, target.isConfigured {
                do {
                    try await history.send(to: target, with: backup)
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
