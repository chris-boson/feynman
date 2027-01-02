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
    /// Part of a day gets the share of the time in which the panels warmed the water. Nil if that didn't show.
    public let panels: PanelHeat.Estimate?
    public var day: LocalDay { LocalDay(seconds: start) }
    public var totalWh: Double { (burnerWh ?? 0) + (rodWh ?? 0) + (panels?.middle ?? 0) }

    public init(from start: Double, to end: Double, oil: OilHistory, rod: RodHistory, panels: PanelHeat = PanelHeat()) {
        self.start = start
        self.end = end
        burnerWh = oil.used(from: start, to: end).map { $0 * Self.wattHoursPerLitre }
        rodWh = rod.sum(from: start, to: end).wattHours
        self.panels = end - start >= Self.shortestDay ? panels.estimate(from: start, to: end) : Self.part(start, end, rod, panels)
    }

    private static func part(_ start: Double, _ end: Double, _ rod: RodHistory, _ panels: PanelHeat) -> PanelHeat.Estimate? {
        guard let warmed = rod.sum(from: start, to: end).hours[.panels] else { return nil }
        let day = LocalDay(seconds: start), from = day.start, to = day.adding(1).start
        guard let all = rod.sum(from: from, to: to).hours[.panels], let heat = panels.estimate(from: from, to: to) else { return nil }
        let share = min(1, warmed / all)
        return PanelHeat.Estimate(low: heat.low * share, middle: heat.middle * share, high: heat.high * share)
    }

    public static func bars(_ detail: Detail, in viewport: Viewport, oil: OilHistory, rod: RodHistory, panels: PanelHeat = PanelHeat()) -> [HeatBar] {
        // Both cover their own years, cut into the same hours, days, weeks and months.
        let stretches = oil.bars(detail, in: viewport).map { ($0.start, $0.end) } + rod.bars(detail, in: viewport).map { ($0.start, $0.end) }
        return Dictionary(stretches) { first, _ in first }.sorted { $0.key < $1.key }.map { HeatBar(from: $0.key, to: $0.value, oil: oil, rod: rod, panels: panels) }
    }
}
