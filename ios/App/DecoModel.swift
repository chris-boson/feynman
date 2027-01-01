import FeynmanCore
import Foundation
import Observation

/// Who is connected to the Decos. Signing in puts the owner out of the Deco app, so it only happens while someone has the
/// page open, at most once each time, and the app stays signed in for the next time.
@MainActor @Observable
final class DecoModel {
    enum Phase: Equatable { case idle, waiting, searching, signingIn, reading, live, ended }

    private(set) var report: DecoReport?
    private(set) var readAt: Date?
    private(set) var phase = Phase.idle
    /// How long the steps of this visit took.
    private(set) var signInTook: TimeInterval?
    private(set) var firstReadTook: TimeInterval?
    private(set) var error: String?
    private(set) var hasPassword: Bool
    private(set) var isRefused = false
    private(set) var trace: [Speed] = []

    struct Speed: Identifiable {
        let at: Date
        let down: Double
        let up: Double
        /// Nothing is known about the time between two visits, so the curve has a gap there.
        let visit: Int
        var id: Date { at }
    }

    @ObservationIgnored private let store = SharedStore.shared
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var signingIn: Task<Session, Error>?

    private struct Session {
        let visit: DecoVisit
        let host: String
        let password: String
    }

    /// After a sign-out on either side, only a tap signs in again. Otherwise this app and the Deco app would push each other out.
    @ObservationIgnored private var isPaused = false

    private static let pause = 5.0
    static let traceLength: TimeInterval = 300

    init() { hasPassword = !store.decoPassword.isEmpty }

    func updatePassword() { hasPassword = !store.decoPassword.isEmpty }

    func resume() { isPaused = false }

    /// Runs until its task is cancelled or the Deco ends the visit.
    func run(_ home: HomeModel) async {
        updatePassword()
        isRefused = store.decoRefusedPassword
        guard hasPassword, !isPaused else { return }
        error = nil
        signInTook = nil
        firstReadTook = nil
        // The last list stays until there is a new one, but not half a list.
        if readAt == nil { report = nil }
        do {
            try await visit(home)
        } catch {
            if case DecoError.wrongPassword = error {
                store.decoRefusedPassword = true
                isRefused = true
            }
            // The next visit may already be under way.
            guard !Task.isCancelled else { return }
            if case DecoError.signedOut = error { isPaused = true }
            self.error = error.localizedDescription
        }
        phase = .ended
    }

    private func visit(_ home: HomeModel) async throws {
        let password = store.decoPassword
        guard !password.isEmpty else { return }
        guard !store.decoRefusedPassword else { throw DecoError.wrongPassword(left: nil) }
        phase = .searching
        // Someone may only be swiping past.
        try await Task.sleep(for: .seconds(0.7))
        if let session, session.password != password || !store.decoHost.isEmpty && store.decoHost != session.host { endSession() }
        // The password must not go to a Deco in someone else's network.
        while !home.isAtHome {
            phase = .waiting
            try await Task.sleep(for: .seconds(1))
        }
        phase = .searching
        if let session, await session.visit.isSignedIn {
            phase = .reading
            do {
                try await follow(session.visit, home.hosts)
            } catch where phase == .reading && !Task.isCancelled {
                // The Deco ended it since the last time, or has a new address.
                self.session = nil
                phase = .searching
            }
        }
        guard let host = await findDeco(near: home.hosts.inverter) else {
            try Task.checkCancellation()
            throw NotFound()
        }

        phase = .signingIn
        let start = Date.now
        // On its own, so that closing the list halfway and opening it again still needs only one sign-in.
        let signingIn = self.signingIn ?? Task {
            let visit = DecoVisit(host: host)
            try await visit.signIn(password: password)
            return Session(visit: visit, host: host, password: password)
        }
        self.signingIn = signingIn
        let result = await signingIn.result
        self.signingIn = nil
        let session = try result.get()
        self.session = session
        try Task.checkCancellation()
        signInTook = -start.timeIntervalSinceNow
        phase = .reading
        try await follow(session.visit, home.hosts)
    }

    /// Until someone asks for the devices again.
    func pause() {
        isPaused = true
        phase = .ended
        endSession()
    }

    private func endSession() {
        guard let visit = session?.visit else { return }
        session = nil
        Task { await visit.signOut() }
    }

    private func follow(_ visit: DecoVisit, _ hosts: DeviceHosts) async throws {
        let known = Dictionary([
            (hosts.inverter, "Inverter"), (hosts.heatingRod, "Heating rod"), (hosts.blinds, "Blinds hub"), (store.airHost, "Air monitor"),
        ]) { first, _ in first }
        let start = Date.now, showsParts = report == nil, number = (trace.last?.visit ?? 0) + 1
        while true {
            do {
                let report = try await visit.report(known: known) { [weak self] in await self?.show($0, showsParts) }
                try Task.checkCancellation()
                self.report = report
                trace = trace.filter { $0.at.timeIntervalSinceNow > -Self.traceLength } + [Speed(at: .now, down: report.down, up: report.up, visit: number)]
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
