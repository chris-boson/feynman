import FeynmanCore
import Foundation
import Observation

/// The mobile signal and data use. Signing in to the router keeps others out for a moment, so it is read when the tab
/// opens and on a pull, never in a loop.
@MainActor @Observable
final class RouterModel {
    private(set) var reading: Reading<RouterReport>?
    private(set) var error: String?
    private(set) var isReading = false
    private(set) var hasPassword = false

    private(set) var log: UsageLog?

    @ObservationIgnored private let store = SharedStore.shared
    @ObservationIgnored private var knownPassword: String?
    @ObservationIgnored private var triedAt = Date.distantPast

    private static let logFile = URL.applicationSupportDirectory.appending(path: "data-use.json")

    init() {
        // One that can't be read stays nil, so that it isn't overwritten.
        if let saved = try? UsageLog.load(Self.logFile) ?? UsageLog() { log = saved }
        reading = store.lastRouter
        hasPassword = !store.routerPassword.isEmpty
    }

    /// - Parameter isAsked: whether someone pulled for it. Otherwise a recent try is enough.
    func read(_ hosts: DeviceHosts, isAsked: Bool = false) async {
        let password = store.routerPassword
        hasPassword = !password.isEmpty
        guard hasPassword else {
            reading = nil
            store.lastRouter = nil
            error = nil
            return
        }
        // Whoever just corrected the password wants to see whether it works.
        let isAsked = isAsked || knownPassword.map { $0 != password } ?? false
        // The router blocks the login after a few wrong attempts.
        guard !store.routerRefusedPassword else {
            knownPassword = password
            return error = RouterError.wrongPassword(attempts: nil).localizedDescription
        }
        guard !isReading, isAsked || triedAt.timeIntervalSinceNow < -60 else { return }
        let host = store.routerHost.isEmpty ? HomeNetworkSearch.router(near: hosts.inverter) ?? "" : store.routerHost
        guard !host.isEmpty else { return }

        isReading = true
        triedAt = .now
        knownPassword = password
        defer { isReading = false }
        let known = Dictionary([
            (hosts.inverter, "Inverter"), (hosts.heatingRod, "Heating rod"), (hosts.blinds, "Blinds hub"), (store.airHost, "Air monitor"),
        ]) { first, _ in first }
        do {
            let report = try await RouterClient(host: host).report(password: password, known: known, triesAnyway: isAsked)
            let reading = Reading(state: report, at: .now)
            self.reading = reading
            store.lastRouter = reading
            if log?.add(report, at: reading.at) == true { try? log?.save(Self.logFile) }
            error = nil
        } catch is CancellationError {
            triedAt = .distantPast
        } catch {
            if case RouterError.wrongPassword = error { store.routerRefusedPassword = true }
            self.error = error.localizedDescription
        }
    }
}
