import Foundation

/// The heat from the oil and from the rod. How much the solar panels add isn't known.
public struct HeatBar: Equatable, Sendable {
    /// A litre of heating oil holds about 10 kWh, and an older boiler turns about 85 % of it into usable heat.
    static let wattHoursPerLitre = 10_000 * 0.85

    public let start: Double
    public let end: Double
    /// For the rooms and the hot water. Nil without oil readings.
    public let burnerWh: Double?
    public let rodWh: Double?
    public var day: LocalDay { LocalDay(seconds: start) }
    public var totalWh: Double { (burnerWh ?? 0) + (rodWh ?? 0) }

    public init(from start: Double, to end: Double, oil: OilHistory, rod: RodHistory) {
        self.start = start
        self.end = end
        burnerWh = oil.used(from: start, to: end).map { $0 * Self.wattHoursPerLitre }
        rodWh = rod.sum(from: start, to: end).wattHours
    }

    public static func bars(_ detail: Detail, in viewport: Viewport, oil: OilHistory, rod: RodHistory) -> [HeatBar] {
        // Both cover their own years, cut into the same days, weeks and months.
        let detail = detail.isPower ? .days : detail
        let stretches = oil.bars(detail, in: viewport).map { ($0.start, $0.end) } + rod.bars(detail, in: viewport).map { ($0.start, $0.end) }
        return Dictionary(stretches) { first, _ in first }.sorted { $0.key < $1.key }.map { HeatBar(from: $0.key, to: $0.value, oil: oil, rod: rod) }
    }
}
