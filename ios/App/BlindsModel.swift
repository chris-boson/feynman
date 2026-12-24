import FeynmanCore
import Foundation
import Observation

@MainActor @Observable
final class BlindsModel {
    struct Item: Identifiable {
        let blind: Blind
        var state: BlindState?
        fileprivate var readAt = Date.distantPast
        var error: String?
        fileprivate var move: Move?
        fileprivate var stoppedAt: Date?

        var id: Int { blind.id }
        var isMoving: Bool { move != nil }
        fileprivate var needsPosition: Bool { isMoving || stoppedAt != nil }
    }

    fileprivate struct Move {
        let target: BlindTarget
        let deadline: Date
    }

    private(set) var items: [Item] = []
    private(set) var error: String?
    private(set) var isLoading = true

    @ObservationIgnored private var client: WaremaClient?
    @ObservationIgnored private var host = ""

    /// Reads the blinds until its task is cancelled. It never moves anything.
    func run(host: String) async {
        if host != self.host {
            items = []
            error = nil
            isLoading = true
        }
        self.host = host
        let client = WaremaClient(host: host)
        self.client = client

        // The hub's radio channel gets busy when it is asked too often, so it is asked quickly only during a move.
        var nextRound = Date.distantPast
        while !Task.isCancelled {
            if items.isEmpty { await load(client) }
            // A blind that doesn't answer takes several seconds, so it mustn't hold up the moving ones.
            let moving = items.filter(\.needsPosition)
            if !moving.isEmpty {
                await refresh(moving, client)
            } else if nextRound < .now {
                await refresh(items, client)
                nextRound = .now.addingTimeInterval(60)
            }
            try? await Task.sleep(for: .seconds(items.isEmpty ? 5 : 1))
        }
    }

    private func refresh(_ items: [Item], _ client: WaremaClient) async {
        for item in items where !Task.isCancelled {
            await refresh(item.id, client)
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    func move(_ blinds: [Blind], to target: (Blind) -> BlindTarget?) async {
        for blind in blinds {
            guard let target = target(blind) else { continue }
            await send(to: blind) { client in
                try await client.move(blind, to: target)
                self.update(blind.id) {
                    $0.move = Move(target: target, deadline: .now.addingTimeInterval(120))
                    $0.stoppedAt = nil
                }
            }
        }
    }

    func stop(_ blinds: [Blind]) async {
        for blind in blinds where blind.canStop {
            await send(to: blind) { client in
                try await client.stop(blind)
                self.update(blind.id) {
                    $0.move = nil
                    // It stopped somewhere on the way, so the last position is wrong.
                    $0.state = nil
                    $0.stoppedAt = .now
                }
            }
        }
    }

    private func send(to blind: Blind, _ command: (WaremaClient) async throws -> Void) async {
        guard let client else { return }
        update(blind.id) { $0.error = nil }
        do {
            try await command(client)
        } catch {
            update(blind.id) { $0.error = "This didn't work. \(error.localizedDescription)" }
        }
    }

    private func load(_ client: WaremaClient) async {
        do {
            let blinds = try await client.blinds()
            guard !Task.isCancelled else { return }
            items = blinds.map { Item(blind: $0) }
            error = blinds.isEmpty ? "The hub doesn't list any slatted blinds." : nil
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }

    private func refresh(_ id: Int, _ client: WaremaClient) async {
        guard let blind = items.first(where: { $0.id == id })?.blind else { return }
        do {
            let state = try await client.state(of: blind)
            guard !Task.isCancelled else { return }
            update(id) { item in
                item.state = state
                item.readAt = .now
                // The blind may still have been moving during the first read after a stop.
                if let stoppedAt = item.stoppedAt, stoppedAt.timeIntervalSinceNow < -3 { item.stoppedAt = nil }
                guard let move = item.move else {
                    item.error = nil
                    return
                }
                if move.target.isReached(by: state) {
                    item.move = nil
                } else if move.deadline < .now {
                    item.move = nil
                    item.error = "It didn't report the position you chose."
                }
            }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            update(id) { item in
                if let move = item.move, move.deadline > .now { return }
                if let stoppedAt = item.stoppedAt, stoppedAt.timeIntervalSinceNow > -120 { return }
                item.move = nil
                item.stoppedAt = nil
                // The hub often misses a read, so one bad round doesn't hide a recent position.
                if item.state != nil, item.readAt.timeIntervalSinceNow > -180 { return }
                item.error = item.state == nil ? "Isn't answering."
                    : "Isn't answering. Position from \(item.readAt.formatted(date: .omitted, time: .shortened))."
            }
        }
    }

    private func update(_ id: Int, _ change: (inout Item) -> Void) {
        if let index = items.firstIndex(where: { $0.id == id }) { change(&items[index]) }
    }
}
