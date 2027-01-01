import FeynmanCore
import Foundation
import Observation

/// The car as Porsche knows it. A failure here stays here.
@MainActor @Observable
final class CarModel {
    private(set) var reading: Reading<CarState>?
    private(set) var error: String?
    private(set) var isLoading = false
    /// What is on its way to the car.
    private(set) var sending: CarCommand?
    private(set) var isSignedIn: Bool

    @ObservationIgnored private let store: SharedStore
    @ObservationIgnored private var client: PorscheClient?
    @ObservationIgnored private var keeper: TokenKeeper?
    @ObservationIgnored private var lastAttempt = Date.distantPast

    init(store: SharedStore) {
        self.store = store
        let token = store.carToken
        isSignedIn = !token.isEmpty
        reading = store.lastCar
        if !token.isEmpty { connect(token, nil) }
    }

    nonisolated static var send: PorscheSend {
        #if DEBUG
        if let simulated = DebugLaunch.porsche { return simulated }
        #endif
        return Porsche.live()
    }

    private func connect(_ refreshToken: String, _ token: OAuthToken?) {
        keeper?.close()
        let keeper = TokenKeeper { [store] in store.saveCarToken($0) }
        self.keeper = keeper
        client = PorscheClient(refreshToken: refreshToken, token: token, send: Self.send) { keeper.keep($0) }
    }

    /// Reads now and then until its task is cancelled.
    func run() async {
        while !Task.isCancelled {
            let last = max(reading?.at ?? .distantPast, lastAttempt)
            // An older version of the app stored less.
            let isOld = reading.map { $0.state.offers == nil } == true && lastAttempt == .distantPast
            if isSignedIn, isOld || abs(last.timeIntervalSinceNow) >= PorscheClient.interval { await refresh() }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    func refresh() async {
        guard let client, !isLoading else { return }
        isLoading = true
        lastAttempt = .now
        defer { isLoading = false }
        do {
            let new = Reading(state: try await client.car(), at: .now)
            guard client === self.client else { return }
            reading = new
            error = nil
            store.remember(new)
        } catch is CancellationError {
            lastAttempt = .distantPast
        } catch {
            if client === self.client { self.error = error.localizedDescription }
        }
    }

    /// Only after the owner has confirmed it.
    func send(_ command: CarCommand) async {
        guard let client, sending == nil else { return }
        sending = command
        defer { sending = nil }
        do {
            try await client.perform(command)
            error = nil
            // Porsche's copy follows a moment later.
            try await Task.sleep(for: .seconds(2))
            await refresh()
        } catch is CancellationError {
        } catch {
            if client === self.client { self.error = error.localizedDescription }
        }
    }

    /// Returns false if the token couldn't be stored.
    func signedIn(_ token: OAuthToken) -> Bool {
        keeper?.close()
        guard store.saveCarToken(token.refresh) else { return false }
        connect(token.refresh, token)
        isSignedIn = true
        error = nil
        Task { await refresh() }
        return true
    }

    func signOut() {
        client = nil
        keeper?.close()
        store.saveCarToken("")
        store.forgetCar()
        isSignedIn = false
        reading = nil
        error = nil
    }
}
