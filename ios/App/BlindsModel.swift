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
        fileprivate var move: BlindMove?
        fileprivate var stoppedAt: Date?

        var id: Int { blind.id }
        fileprivate(set) var isMoving = false
        fileprivate var needsPosition: Bool { move != nil || stoppedAt != nil }
    }

    private(set) var items: [Item] = []
    private(set) var error: String?
    private(set) var isLoading = true

    @ObservationIgnored private var client: WaremaClient?
    @ObservationIgnored private var host = ""
    @ObservationIgnored private var commandsInProgress = 0
    /// Blinds get their commands one after the other. A newer command replaces one that is still waiting.
    @ObservationIgnored private var latestCommand: [Int: UUID] = [:]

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
        // Even then, reads share the radio with the move, so they leave gaps.
        var nextRound = Date.distantPast
        var nextMoveRound = Date.distantPast
        while !Task.isCancelled {
            if items.isEmpty { await load(client) }
            // A blind that doesn't answer takes several seconds, so it mustn't hold up the moving ones.
            let moving = items.filter(\.needsPosition)
            if commandsInProgress > 0 {
                nextMoveRound = .now.addingTimeInterval(3)
            } else if !moving.isEmpty {
                if nextMoveRound < .now {
                    await refresh(moving, client, attempts: 1)
                    nextMoveRound = .now.addingTimeInterval(4)
                }
                for item in moving { judge(item.id) }
            } else if nextRound < .now {
                await refresh(items, client)
                nextRound = .now.addingTimeInterval(60)
            }
            try? await Task.sleep(for: .seconds(items.isEmpty ? 5 : 1))
        }
    }

    private func refresh(_ items: [Item], _ client: WaremaClient, attempts: Int = WaremaClient.attempts) async {
        for item in items where !Task.isCancelled && commandsInProgress == 0 {
            await refresh(item.id, client, attempts)
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    func move(_ blinds: [Blind], to target: (Blind) -> BlindTarget?) async {
        let targets = blinds.compactMap { blind in target(blind).map { (blind, $0) } }
        let command = begin(targets.map(\.0)) { $0.isMoving = true }
        for (blind, target) in targets where latestCommand[blind.id] == command {
            await send(to: blind) { client in
                try await client.move(blind, to: target)
                guard self.latestCommand[blind.id] == command else { return }
                self.update(blind.id) {
                    // After an earlier stop or failure the last position may be wrong.
                    $0.move = BlindMove(target: target, before: $0.stoppedAt == nil ? $0.state : nil, at: .now)
                    $0.stoppedAt = nil
                }
            }
        }
    }

    func stop(_ blinds: [Blind]) async {
        let blinds = blinds.filter(\.canStop)
        let command = begin(blinds) { $0.isMoving = false }
        for blind in blinds where latestCommand[blind.id] == command {
            await send(to: blind) { client in
                try await client.stop(blind)
                guard self.latestCommand[blind.id] == command else { return }
                self.update(blind.id) {
                    $0.move = nil
                    // It stopped somewhere on the way, so the last position is wrong.
                    $0.state = nil
                    $0.stoppedAt = .now
                }
            }
        }
    }

    private func begin(_ blinds: [Blind], _ change: (inout Item) -> Void) -> UUID {
        let command = UUID()
        for blind in blinds {
            latestCommand[blind.id] = command
            update(blind.id, change)
        }
        return command
    }

    private func send(to blind: Blind, _ command: (WaremaClient) async throws -> Void) async {
        guard let client else { return }
        commandsInProgress += 1
        defer { commandsInProgress -= 1 }
        update(blind.id) { $0.error = nil }
        do {
            try await command(client)
        } catch {
            update(blind.id) {
                $0.isMoving = false
                $0.error = "This didn't work. \(error.localizedDescription)"
            }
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

    /// Everything recently sent to the hub, with its answers.
    func hubLog() async -> String {
        await client?.log.joined(separator: "\n") ?? ""
    }

    private func judge(_ id: Int) {
        update(id) { item in
            guard let move = item.move else { return }
            switch move.progress(at: .now) {
            case .moving, .arrived:
                item.error = nil
                item.isMoving = move.progress(at: .now) == .moving
            case .notStarted:
                item.isMoving = false
                item.error = "Didn't start. The hub took the command, but the blind hasn't moved. Try again."
            case .noAnswer:
                item.isMoving = false
                item.error = "The hub took the command, but can't tell whether the blind moves."
            case .stoppedElsewhere:
                item.isMoving = false
                item.error = "It didn't report the position you chose."
            }
            if !move.isWorthWatching(at: .now) {
                item.move = nil
                item.isMoving = false
            }
        }
    }

    private func refresh(_ id: Int, _ client: WaremaClient, _ attempts: Int) async {
        guard let blind = items.first(where: { $0.id == id })?.blind else { return }
        do {
            let state = try await client.state(of: blind, attempts: attempts)
            guard !Task.isCancelled else { return }
            update(id) { item in
                item.state = state
                item.readAt = .now
                // The blind may still have been moving during the first read after a stop.
                if let stoppedAt = item.stoppedAt, stoppedAt.timeIntervalSinceNow < -3 { item.stoppedAt = nil }
                if item.move == nil { item.error = nil } else { item.move?.report(state) }
            }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            update(id) { item in
                if item.move != nil { return }
                if let stoppedAt = item.stoppedAt, stoppedAt.timeIntervalSinceNow > -120 { return }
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
