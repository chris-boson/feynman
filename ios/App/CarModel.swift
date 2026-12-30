import FeynmanCore
import Foundation
import Observation

/// Lets a client store new tokens until its sign-in ends, because one may arrive just after the owner signed out.
private final class TokenKeeper: @unchecked Sendable {
    private let store: SharedStore
    private let lock = NSLock()
    private var isOpen = true

    init(_ store: SharedStore) { self.store = store }

    func keep(_ token: String) { lock.withLock { if isOpen { store.saveCarToken(token) } } }
    func close() { lock.withLock { isOpen = false } }
}

/// The car as Porsche knows it. A failure here stays here.
@MainActor @Observable
final class CarModel {
    private(set) var reading: Reading<CarState>?
    private(set) var error: String?
    private(set) var isLoading = false
    /// The target that is on its way to the car.
    private(set) var sending: Int?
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

    private func connect(_ refreshToken: String, _ token: PorscheToken?) {
        keeper?.close()
        let keeper = TokenKeeper(store)
        self.keeper = keeper
        client = PorscheClient(refreshToken: refreshToken, token: token, send: Self.send) { keeper.keep($0) }
    }

    /// Reads now and then until its task is cancelled.
    func run() async {
        while !Task.isCancelled {
            let last = max(reading?.at ?? .distantPast, lastAttempt)
            if isSignedIn, abs(last.timeIntervalSinceNow) >= PorscheClient.interval { await refresh() }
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
    func setTarget(_ percent: Int) async {
        guard let client, sending == nil else { return }
        sending = percent
        defer { sending = nil }
        do {
            try await client.setTarget(percent)
            error = nil
            await refresh()
        } catch is CancellationError {
        } catch {
            if client === self.client { self.error = error.localizedDescription }
        }
    }

    /// Returns false if the token couldn't be stored.
    func signedIn(_ token: PorscheToken) -> Bool {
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
