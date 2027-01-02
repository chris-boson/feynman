import Foundation

/// The heat from the oil, the rod and the solar panels.
public struct HeatBar: Equatable, Sendable {
    /// A litre of heating oil holds about 10 kWh, and an older boiler turns about 85 % of it into usable heat.
    public static let wattHoursPerLitre = 10_000 * 0.85

    public let start: Double
    public let end: Double
    /// For the rooms and the hot water. Nil without oil readings.
    public let burnerWh: Double?
    public let rodWh: Double?
    /// While nobody measured the rod.
    public let estimatedRodWh: Double
    /// The part of the burner's heat for which neither the meter nor the water tells when it was.
    public let estimatedBurnerWh: Double
    public let isBurnerEstimated: Bool
    public let panels: PanelHeat.Estimate?
    /// The part of the panels' heat from daylight without readings of the water.
    public let unseenPanelsWh: Double
    public var day: LocalDay { LocalDay(seconds: start) }
    public var totalWh: Double { (burnerWh ?? 0) + (rodWh ?? 0) + estimatedRodWh + (panels?.middle ?? 0) }

    public init(from start: Double, to end: Double, oil: OilHistory, rod: RodHistory, panels: PanelHeat = PanelHeat()) {
        self.start = start
        self.end = end
        let bar = oil.bar(from: start, to: end)
        burnerWh = bar.map { $0.litres * Self.wattHoursPerLitre }
        let sum = rod.sum(from: start, to: end)
        rodWh = sum.wattHours
        estimatedRodWh = sum.estimatedWattHours
        estimatedBurnerWh = (bar?.estimatedLitres ?? 0) * Self.wattHoursPerLitre
        isBurnerEstimated = bar?.isEstimated ?? false
        self.panels = panels.estimate(from: start, to: end)
        unseenPanelsWh = (self.panels?.middle ?? 0) * rod.unseenSunShare(from: start, to: end)
    }

    public static func bars(_ detail: Detail, in viewport: Viewport, oil: OilHistory, rod: RodHistory, panels: PanelHeat = PanelHeat()) -> [HeatBar] {
        // Both cover their own years, cut into the same hours, days, weeks and months.
        let stretches = oil.bars(detail, in: viewport).map { ($0.start, $0.end) } + rod.bars(detail, in: viewport).map { ($0.start, $0.end) }
        return Dictionary(stretches) { first, _ in first }.sorted { $0.key < $1.key }.map { HeatBar(from: $0.key, to: $0.value, oil: oil, rod: rod, panels: panels) }
    }
}
