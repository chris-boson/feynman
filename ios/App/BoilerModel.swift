import FeynmanCore
import Foundation
import Observation

/// The boiler as Viessmann knows it. A failure here stays here.
@MainActor @Observable
final class BoilerModel {
    private(set) var reading: Reading<BoilerState>?
    private(set) var error: String?
    private(set) var isLoading = false
    /// The mode that is on its way to the boiler.
    private(set) var sending: BoilerMode?
    private(set) var isSignedIn: Bool

    @ObservationIgnored private(set) var log = BoilerLog()
    /// Stays until the app starts again, because no hours are kept meanwhile.
    @ObservationIgnored private var logError: String?
    private static let logFile = URL.applicationSupportDirectory.appending(path: "boiler.json")

    /// Viessmann allows 1,450 requests a day.
    private static let interval: TimeInterval = 5 * 60

    @ObservationIgnored private let store: SharedStore
    @ObservationIgnored private var client: ViessmannClient?
    @ObservationIgnored private var keeper: TokenKeeper?
    @ObservationIgnored private var lastAttempt = Date.distantPast

    init(store: SharedStore) {
        self.store = store
        let token = store.boilerToken
        isSignedIn = !token.isEmpty
        reading = store.lastBoiler
        do {
            log = try BoilerLog.load(Self.logFile) ?? BoilerLog()
        } catch {
            logError = "The burner's saved hours can't be read, so no new ones are kept. \(error.localizedDescription)"
            self.error = logError
        }
        if !token.isEmpty { connect(token, nil) }
    }

    nonisolated static var send: HTTPSend {
        #if DEBUG
        if let simulated = DebugLaunch.viessmann { return simulated }
        #endif
        return HTTP.live
    }

    private func connect(_ refreshToken: String, _ token: OAuthToken?) {
        keeper?.close()
        let keeper = TokenKeeper { [store] in store.saveBoilerToken($0) }
        self.keeper = keeper
        client = ViessmannClient(clientID: store.boilerClientID, refreshToken: refreshToken, token: token, send: Self.send) { keeper.keep($0) }
    }

    /// Reads now and then until its task is cancelled.
    func run() async {
        while !Task.isCancelled {
            if isSignedIn, sending == nil, abs(lastAttempt.timeIntervalSinceNow) >= Self.interval { await refresh() }
            try? await Task.sleep(for: .seconds(10))
        }
    }

    func refresh() async {
        guard let client, !isLoading else { return }
        isLoading = true
        lastAttempt = .now
        defer { isLoading = false }
        do {
            show(try await client.boiler(), from: client)
        } catch is CancellationError {
            lastAttempt = .distantPast
        } catch {
            fail(error, from: client)
        }
    }

    /// Only after the owner has confirmed it.
    func switchTo(_ mode: BoilerMode) async {
        guard let client, sending == nil else { return }
        sending = mode
        error = nil
        defer { sending = nil }
        do {
            show(try await client.setMode(mode), from: client)
        } catch is CancellationError {
        } catch {
            fail(error, from: client)
        }
    }

    /// Returns false if the token couldn't be stored.
    func signedIn(_ token: OAuthToken, clientID: String) -> Bool {
        keeper?.close()
        guard store.saveBoilerToken(token.refresh) else { return false }
        store.boilerClientID = clientID
        connect(token.refresh, token)
        isSignedIn = true
        error = nil
        Task { await refresh() }
        return true
    }

    func signOut() {
        client = nil
        keeper?.close()
        store.saveBoilerToken("")
        store.lastBoiler = nil
        isSignedIn = false
        reading = nil
        error = nil
    }

    private func show(_ state: BoilerState, from client: ViessmannClient) {
        guard client === self.client else { return }
        reading = Reading(state: state, at: .now)
        store.lastBoiler = reading
        error = logError
        if logError == nil, log.add(state, at: .now) {
            do { try log.save(Self.logFile) } catch { self.error = "The burner's hours couldn't be stored. \(error.localizedDescription)" }
        }
    }

    private func fail(_ error: Error, from client: ViessmannClient) {
        if client === self.client { self.error = error.localizedDescription }
    }
}
