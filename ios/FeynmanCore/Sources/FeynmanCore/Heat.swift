import Foundation

/// The heat from the oil, the rod and the solar panels.
public struct HeatBar: Equatable, Sendable {
    /// A litre of heating oil holds about 10 kWh, and an older boiler turns about 85 % of it into usable heat.
    static let wattHoursPerLitre = 10_000 * 0.85

    /// When the clocks go forward.
    private static let shortestDay = 23 * 3600.0

    public let start: Double
    public let end: Double
    /// For the rooms and the hot water. Nil without oil readings.
    public let burnerWh: Double?
    public let rodWh: Double?
    /// Nil for less than a day, because the estimate doesn't know at what time the sun shone.
    public let panels: PanelHeat.Estimate?
    public var day: LocalDay { LocalDay(seconds: start) }
    public var totalWh: Double { (burnerWh ?? 0) + (rodWh ?? 0) + (panels?.middle ?? 0) }

    public init(from start: Double, to end: Double, oil: OilHistory, rod: RodHistory, panels: PanelHeat = PanelHeat()) {
        self.start = start
        self.end = end
        burnerWh = oil.used(from: start, to: end).map { $0 * Self.wattHoursPerLitre }
        rodWh = rod.sum(from: start, to: end).wattHours
        self.panels = end - start >= Self.shortestDay ? panels.estimate(from: start, to: end) : nil
    }

    public static func bars(_ detail: Detail, in viewport: Viewport, oil: OilHistory, rod: RodHistory, panels: PanelHeat = PanelHeat()) -> [HeatBar] {
        // Both cover their own years, cut into the same days, weeks and months.
        let detail = detail.isPower ? .days : detail
        let stretches = oil.bars(detail, in: viewport).map { ($0.start, $0.end) } + rod.bars(detail, in: viewport).map { ($0.start, $0.end) }
        return Dictionary(stretches) { first, _ in first }.sorted { $0.key < $1.key }.map { HeatBar(from: $0.key, to: $0.value, oil: oil, rod: rod, panels: panels) }
    }
}
