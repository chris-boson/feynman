import FeynmanCore
import Foundation
import Observation

@MainActor @Observable
final class AirModel {
    private(set) var reading: Reading<AirReading>?
    private(set) var isSearching = false
    private(set) var error: String?
    /// Until then it is too early to say that there is no monitor.
    private(set) var hasLooked = false

    @ObservationIgnored private var store = SharedStore.shared
    @ObservationIgnored private var searchedAt = Date.distantPast

    /// Reads the monitor until its task is cancelled.
    /// - Parameter homeAddress: the address of a device that just answered, or nil away from home.
    func run(homeAddress: () -> String?) async {
        let start = Date.now
        while !Task.isCancelled {
            await refresh()
            let isMissing = reading?.isCurrent() != true
            // The search runs again now and then, because the local interface may only now be switched on.
            if isMissing, searchedAt.timeIntervalSinceNow < -120, let home = homeAddress() { await search(near: home) }
            // Away from home no search ever starts.
            if start.timeIntervalSinceNow < -6 { hasLooked = true }
            // The monitor measures every ten seconds.
            try? await Task.sleep(for: .seconds(reading?.isCurrent() == true ? 10 : 1))
        }
    }

    func searchAgain() { searchedAt = .distantPast }

    private func refresh() async {
        guard !store.airHost.isEmpty else { return }
        do {
            reading = Reading(state: try await AwairClient(host: store.airHost).fetch(), at: .now)
            error = nil
        } catch is CancellationError {
        } catch {
            if reading?.isCurrent() != true { self.error = error.localizedDescription }
        }
    }

    private func search(near home: String) async {
        isSearching = true
        defer { isSearching = false }
        let found = await AwairClient.find(near: home)
        // An unfinished search, for example because the app was closed, doesn't count.
        guard !Task.isCancelled else { return }
        searchedAt = .now
        hasLooked = true
        if let found {
            store.airHost = found
            await refresh()
        }
    }
}
