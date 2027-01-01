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
        /// From an earlier use of the app, or the blind hasn't answered for a while.
        var isOld: Bool { state != nil && readAt.timeIntervalSinceNow < -180 }
        var positionTime: String {
            Calendar.current.isDateInToday(readAt) ? readAt.formatted(date: .omitted, time: .shortened)
                : readAt.formatted(.dateTime.day().month().hour().minute())
        }
        fileprivate var needsPosition: Bool { move != nil || stoppedAt != nil }
    }

    private(set) var items: [Item] = []
    private(set) var error: String?
    private(set) var isLoading = true
    /// Someone is moving blinds, which needs the hub more than anything else.
    var isBusy: Bool { commandsInProgress > 0 || items.contains(where: \.isMoving) }

    @ObservationIgnored private var client: WaremaClient?
    @ObservationIgnored private var host = ""
    @ObservationIgnored private let store: SharedStore
    @ObservationIgnored private var reads = BlindReads()
    @ObservationIgnored private var hasList = false
    @ObservationIgnored private var commandsInProgress = 0
    /// Blinds get their commands one after the other. A newer command replaces one that is still waiting.
    @ObservationIgnored private var latestCommand: [Int: UUID] = [:]

    init(store: SharedStore = .shared) { self.store = store }

    /// Reads the blinds until its task is cancelled. It never moves anything.
    func run(host: String) async {
        if host != self.host {
            let known = store.lastBlinds.flatMap { $0.host == host ? $0.blinds : nil } ?? []
            items = known.map { Item(blind: $0.blind, state: $0.state, readAt: $0.readAt) }
            error = nil
            isLoading = items.isEmpty
            hasList = false
        }
        self.host = host
        reads = BlindReads(answered: Dictionary(items.map { ($0.id, $0.readAt) }) { first, _ in first })
        let client = WaremaClient(host: host)
        self.client = client

        // The hub's radio channel gets busy when it is asked too often, so it is asked quickly only during a move.
        // Even then, reads share the radio with the move, so they leave gaps.
        var nextList = Date.distantPast
        var nextMoveRound = Date.distantPast
        while !Task.isCancelled {
            if !hasList, nextList < .now, commandsInProgress == 0 {
                await load(client)
                nextList = .now.addingTimeInterval(items.isEmpty ? 5 : 30)
            }
            // A blind that doesn't answer takes several seconds, so it mustn't hold up the moving ones.
            let moving = items.filter(\.needsPosition)
            if commandsInProgress > 0 {
                nextMoveRound = .now.addingTimeInterval(3)
            } else if !moving.isEmpty {
                if nextMoveRound < .now {
                    await refresh(moving, client)
                    nextMoveRound = .now.addingTimeInterval(4)
                }
                for item in moving { judge(item.id) }
            } else if let id = reads.next(of: items.map(\.id), at: .now) {
                await refresh(id, client)
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func refresh(_ items: [Item], _ client: WaremaClient) async {
        for item in items where !Task.isCancelled && commandsInProgress == 0 {
            await refresh(item.id, client)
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
                    // After an earlier stop or failure, or after a long time, the last position may be wrong.
                    $0.move = BlindMove(target: target, before: $0.stoppedAt == nil && !$0.isOld ? $0.state : nil, at: .now)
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
            let blinds = try await client.blinds(attempts: items.isEmpty ? WaremaClient.attempts : 1)
            guard !Task.isCancelled else { return }
            // Something may have been moved meanwhile.
            if blinds != items.map(\.blind) {
                items = blinds.map { blind in
                    let known = items.first { $0.id == blind.id }
                    return Item(blind: blind, state: known?.state, readAt: known?.readAt ?? .distantPast)
                }
            }
            hasList = !blinds.isEmpty
            remember()
            error = blinds.isEmpty ? "The hub doesn't list any slatted blinds." : nil
        } catch is CancellationError {
            return
        } catch {
            // With known blinds, a busy hub isn't worth a message yet: reading them goes on.
            if items.isEmpty || error as? DeviceError == .unreachable { self.error = error.localizedDescription }
        }
        isLoading = false
    }

    private func remember() {
        store.lastBlinds = KnownBlinds(host: host, blinds: items.map { .init(blind: $0.blind, state: $0.state, readAt: $0.readAt) })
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
                item.error = "Didn't start. Try again."
            case .noAnswer:
                item.isMoving = false
                item.error = "No answer, so it may not have moved."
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

    private func refresh(_ id: Int, _ client: WaremaClient) async {
        guard let blind = items.first(where: { $0.id == id })?.blind else { return }
        do {
            let state = try await client.state(of: blind, attempts: 1)
            guard !Task.isCancelled else { return }
            reads.answered(id, at: .now)
            error = nil
            update(id) { item in
                item.state = state
                item.readAt = .now
                // The blind may still have been moving during the first read after a stop.
                if let stoppedAt = item.stoppedAt, stoppedAt.timeIntervalSinceNow < -3 { item.stoppedAt = nil }
                if item.move == nil { item.error = nil } else { item.move?.report(state) }
            }
            remember()
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            reads.missed(id, at: .now)
            let isMissing = reads.isMissing(id)
            update(id) { item in
                if item.move != nil { return }
                if let stoppedAt = item.stoppedAt, stoppedAt.timeIntervalSinceNow > -120 { return }
                item.stoppedAt = nil
                // The hub often misses a read, so one bad round doesn't hide a recent position.
                guard isMissing, item.state == nil || item.isOld, self.error == nil else { return }
                item.error = item.state == nil ? "Isn't answering."
                    : "Isn't answering. Position from \(item.positionTime)."
            }
        }
    }

    private func update(_ id: Int, _ change: (inout Item) -> Void) {
        if let index = items.firstIndex(where: { $0.id == id }) { change(&items[index]) }
    }
}
