import FeynmanCore
import Foundation
import Observation

/// Who is connected to the Decos. Signing in puts the owner out of the Deco app, so it only happens while someone has the
/// list open, and once each time.
@MainActor @Observable
final class DecoModel {
    enum Phase: Equatable { case idle, searching, signingIn, reading, live, ended }

    private(set) var report: DecoReport?
    private(set) var readAt: Date?
    private(set) var phase = Phase.idle
    /// How long the steps of this visit took.
    private(set) var signInTook: TimeInterval?
    private(set) var firstReadTook: TimeInterval?
    private(set) var error: String?
    private(set) var hasPassword: Bool

    @ObservationIgnored private let store = SharedStore.shared

    private static let pause = 5.0

    init() { hasPassword = !store.decoPassword.isEmpty }

    func updatePassword() { hasPassword = !store.decoPassword.isEmpty }

    /// Runs until its task is cancelled or the Deco ends the visit.
    func run(_ home: HomeModel) async {
        updatePassword()
        error = nil
        signInTook = nil
        firstReadTook = nil
        // The last list stays until there is a new one.
        do {
            try await visit(home)
        } catch {
            if case DecoError.wrongPassword = error { store.decoRefusedPassword = true }
            // The next visit may already be under way.
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        phase = .ended
    }

    private func visit(_ home: HomeModel) async throws {
        let password = store.decoPassword
        guard !password.isEmpty else { return }
        guard !store.decoRefusedPassword else { throw DecoError.wrongPassword(left: nil) }
        phase = .searching
        // The password must not go to a Deco in someone else's network.
        for _ in 0..<5 where !home.isAtHome { try await Task.sleep(for: .seconds(1)) }
        guard home.isAtHome else { throw DeviceError.unreachable }
        guard let host = await findDeco(near: home.hosts.inverter) else {
            try Task.checkCancellation()
            throw NotFound()
        }

        phase = .signingIn
        let visit = DecoVisit(host: host), start = Date.now
        do {
            try await visit.signIn(password: password)
            signInTook = -start.timeIntervalSinceNow
            phase = .reading
            try await follow(visit, home.hosts)
        } catch {
            await signOut(visit)
            throw error
        }
    }

    private func follow(_ visit: DecoVisit, _ hosts: DeviceHosts) async throws {
        let known = Dictionary([
            (hosts.inverter, "Inverter"), (hosts.heatingRod, "Heating rod"), (hosts.blinds, "Blinds hub"), (store.airHost, "Air monitor"),
        ]) { first, _ in first }
        let start = Date.now, showsParts = report == nil
        while true {
            do {
                report = try await visit.report(known: known) { [weak self] in await self?.show($0, showsParts) }
                if phase != .live { firstReadTook = -start.timeIntervalSinceNow }
                // The next visit goes straight to the main one.
                if phase != .live, store.decoHost.isEmpty, let main = await visit.mainAddress { store.foundDeco = main }
                readAt = .now
                phase = .live
                error = nil
            } catch DeviceError.unreachable where phase == .live {
                // A short gap. Asking again needs no new login.
                error = DeviceError.unreachable.localizedDescription
            }
            try await Task.sleep(for: .seconds(Self.pause))
        }
    }

    /// Only for the first list, because later parts would make devices come and go.
    private func show(_ part: DecoReport, _ showsParts: Bool) {
        if showsParts, phase == .reading, !Task.isCancelled { report = part }
    }

    /// On its own, because the list may already be closed.
    private func signOut(_ visit: DecoVisit) async { await Task { await visit.signOut() }.value }

    private func findDeco(near inverter: String) async -> String? {
        if !store.decoHost.isEmpty { return store.decoHost }
        let found = store.foundDeco
        if !found.isEmpty, await DecoVisit.isDeco(found) { return found }
        let new = await HomeNetworkSearch.find(near: inverter) { await DecoVisit.isDeco($0) }
        if let new { store.foundDeco = new }
        return new
    }

    private struct NotFound: LocalizedError {
        var errorDescription: String? { "No Deco answers in your home network. You can enter the address of one in the settings." }
    }
}
