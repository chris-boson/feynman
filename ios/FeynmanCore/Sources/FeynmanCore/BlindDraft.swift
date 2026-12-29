/// The setting being put together in the controls, for one blind or several at once.
/// Untouched values follow the blinds, so nothing moves to a position that nobody chose.
public struct BlindDraft: Equatable, Sendable {
    public var height: Int?
    public var slatAngle: Int?

    public init(height: Int? = nil, slatAngle: Int? = nil) {
        self.height = height
        self.slatAngle = slatAngle
    }

    public var isEmpty: Bool { height == nil && slatAngle == nil }

    /// Nil when the position is unknown or the blinds differ.
    public func shownHeight(_ states: [BlindState]) -> Int? {
        height ?? Self.common(states.compactMap(\.height), tolerance: 3)
    }

    public func shownAngle(_ states: [BlindState]) -> Int? {
        // Raised blinds have no slats to look at.
        slatAngle ?? Self.common(states.filter { ($0.height ?? 100) > 2 }.compactMap(\.slatAngle), tolerance: 8)
    }

    /// What the controls show is what is sent, except for values that nobody touched and that differ.
    public func target(for blind: Blind, among states: [BlindState]) -> BlindTarget? {
        if isEmpty { return nil }
        if height == 0 { return blind.target(for: .up) }
        return BlindTarget(height: height, slatAngle: blind.slats == nil ? nil : shownAngle(states))
    }

    private static func common(_ values: [Double], tolerance: Double) -> Int? {
        guard let low = values.min(), let high = values.max(), high - low <= tolerance else { return nil }
        return Int(((low + high) / 2).rounded())
    }
}
