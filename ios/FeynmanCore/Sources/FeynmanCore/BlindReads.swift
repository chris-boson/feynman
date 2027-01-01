import Foundation

/// Decides which blind to read next. The hub reaches them by radio, one at a time, and often misses one.
/// So each gets one try before any gets a second, and the pauses after misses grow.
public struct BlindReads: Equatable, Sendable {
    private static let pauses = [2.0, 4, 8, 16, 30, 60]
    private static let refresh = 60.0
    private static let missingAfter = 4

    private var nextAt: [Int: Date] = [:]
    private var misses: [Int: Int] = [:]
    private var silent: Set<Int> = []

    /// - Parameter answered: when each last answered in an earlier use. One that never did is likely to take long again,
    ///   so it comes after the others.
    public init(answered: [Int: Date] = [:]) {
        silent = Set(answered.filter { $0.value == .distantPast }.keys)
        nextAt = answered.mapValues { $0.addingTimeInterval(Self.refresh) }
    }

    public func next(of ids: [Int], at now: Date) -> Int? {
        func time(_ id: Int) -> Date { nextAt[id] ?? .distantPast }
        let due = ids.filter { time($0) <= now }
        return (due.contains { !silent.contains($0) } ? due.filter { !silent.contains($0) } : due).min { time($0) < time($1) }
    }

    public mutating func answered(_ id: Int, at now: Date) {
        misses[id] = nil
        silent.remove(id)
        nextAt[id] = now.addingTimeInterval(Self.refresh)
    }

    public mutating func missed(_ id: Int, at now: Date) {
        let count = (misses[id] ?? 0) + 1
        misses[id] = count
        silent.remove(id)
        nextAt[id] = now.addingTimeInterval(Self.pauses[min(count, Self.pauses.count) - 1])
    }

    public func isMissing(_ id: Int) -> Bool { (misses[id] ?? 0) >= Self.missingAfter }
}

/// The blinds as last seen, so that they can be shown and moved before the hub has answered.
public struct KnownBlinds: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let blind: Blind
        public let state: BlindState?
        public let readAt: Date

        public init(blind: Blind, state: BlindState?, readAt: Date) {
            self.blind = blind
            self.state = state
            self.readAt = readAt
        }
    }

    public let host: String
    public let blinds: [Entry]

    public init(host: String, blinds: [Entry]) {
        self.host = host
        self.blinds = blinds
    }
}
