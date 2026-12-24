import Foundation

/// Follows one move by the positions that the hub reports. The hub accepts a move before the blind has got it by radio,
/// so only a new position shows that the blind really started.
public struct BlindMove: Equatable, Sendable {
    public enum Progress: Equatable, Sendable {
        case moving, arrived
        /// It still reports the position from before the move.
        case notStarted
        case noAnswer
        case stoppedElsewhere
    }

    static let startsWithin = 20.0
    static let answersWithin = 40.0
    static let endsWithin = 120.0

    public let target: BlindTarget
    public let startedAt: Date
    private let before: BlindState?
    private var latest: BlindState?

    public init(target: BlindTarget, before: BlindState?, at startedAt: Date) {
        self.target = target
        self.before = before
        self.startedAt = startedAt
    }

    public mutating func report(_ state: BlindState) { latest = state }

    public func progress(at now: Date) -> Progress {
        let elapsed = now.timeIntervalSince(startedAt)
        guard let latest else { return elapsed > Self.answersWithin ? .noAnswer : .moving }
        if target.isReached(by: latest) { return .arrived }
        if let before, before.isSamePosition(as: latest) { return elapsed > Self.startsWithin ? .notStarted : .moving }
        return elapsed > Self.endsWithin ? .stoppedElsewhere : .moving
    }

    /// A late answer can still show that the blind started after all.
    public func isWorthWatching(at now: Date) -> Bool {
        progress(at: now) != .arrived && now.timeIntervalSince(startedAt) <= Self.endsWithin
    }
}

private extension BlindState {
    func isSamePosition(as other: BlindState) -> Bool {
        func same(_ a: Double?, _ b: Double?) -> Bool { a == b || abs((a ?? .infinity) - (b ?? .infinity)) <= 1 }
        return same(height, other.height) && same(slatAngle, other.slatAngle)
    }
}
