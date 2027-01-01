import Foundation

/// A slatted blind as the Warema hub describes it.
public struct Blind: Identifiable, Codable, Equatable, Sendable {
    public struct Slats: Codable, Equatable, Sendable {
        let actionId: Int
        public let minAngle: Int
        public let maxAngle: Int
    }

    public let id: Int
    public let name: String
    public let room: String?
    public let slats: Slats?
    let driveActionId: Int
    let stopActionId: Int?

    public var canStop: Bool { stopActionId != nil }

    /// The same end positions that the hub's own app uses, taken from Home Assistant's integration.
    public func target(for preset: BlindPreset) -> BlindTarget {
        switch preset {
        case .up: BlindTarget(height: 0, slatAngle: slats?.minAngle)
        case .shade: BlindTarget(height: 100, slatAngle: slats.map { min(max(0, $0.minAngle), $0.maxAngle) })
        case .closed: BlindTarget(height: 100, slatAngle: slats?.maxAngle)
        }
    }
}

public enum BlindPreset: CaseIterable, Sendable {
    case up, shade, closed
}

/// Height in percent, 0 = fully raised. Slat angle in degrees, 0 = horizontal.
public struct BlindTarget: Equatable, Sendable {
    public var height: Int?
    public var slatAngle: Int?

    public init(height: Int? = nil, slatAngle: Int? = nil) {
        self.height = height
        self.slatAngle = slatAngle
    }

    public func isReached(by state: BlindState) -> Bool {
        // The motors stop a little beside the requested position. Raised slats have no meaningful angle.
        let heightReached = height.map { target in state.height.map { abs($0 - Double(target)) <= 3 } ?? false } ?? true
        let angleReached = slatAngle.map { target in state.slatAngle.map { abs($0 - Double(target)) <= 8 } ?? false } ?? true
        return heightReached && (height == 0 || angleReached)
    }
}

public struct BlindState: Codable, Equatable, Sendable {
    public var height: Double?
    public var slatAngle: Double?
    /// The hub refuses to move it, for example because of wind.
    public var isBlocked: Bool
    /// The hub lost the radio link to the blind.
    public var isOutOfReach: Bool

    public init(height: Double? = nil, slatAngle: Double? = nil, isBlocked: Bool = false, isOutOfReach: Bool = false) {
        self.height = height
        self.slatAngle = slatAngle
        self.isBlocked = isBlocked
        self.isOutOfReach = isOutOfReach
    }

    public func summary(for blind: Blind) -> String {
        guard let height else { return "Position unknown" }
        if height <= 2 { return "Up" }
        let position = height >= 98 ? "Down" : "\(Int(height.rounded())) % down"
        guard let slats = blind.slats, let slatAngle else { return position }
        if abs(slatAngle) <= 8 { return "\(position), slats open" }
        if slatAngle >= Double(slats.maxAngle) - 8 { return "\(position), slats closed" }
        return "\(position), slats at \(Int(slatAngle.rounded()))°"
    }
}
