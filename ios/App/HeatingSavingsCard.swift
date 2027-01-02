import FeynmanCore
import SwiftUI

/// What the reduced mode, the heating rod and the solar panels saved in the visible stretch.
struct HeatingSavingsCard: View {
    let oil: OilModel
    let rod: RodModel
    let energy: HistoryModel
    let model: TimelineModel
    @State private var savings = HeatingSavings()
    @State private var isVisible = false

    private static let wattHoursPerLitre = HeatBar.wattHoursPerLitre

    private struct Line: Identifiable {
        let name: String
        let color: Color
        let litres: Double?
        /// For the oil alone, or less the electricity.
        let euros: Double?
        let note: String
        var id: String { name }
    }

    // Nobody sees it follow every step of a drag while it is off the screen, but the graphs would stutter.
    private var range: Viewport { isVisible ? model.shown : model.settled }
    private var price: Double? { energy.prices.oilPerLitre }

    var body: some View {
        let lines = [reducedMode, heatingRod, panels]
        let litres = lines.compactMap(\.litres), euros = lines.compactMap(\.euros)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Heating savings").font(.headline)
                Spacer()
                Text((price == nil ? litres : euros).isEmpty ? "–" : "~ " + (price == nil ? Format.litres(litres.reduce(0, +)) : Format.roundMoney(euros.reduce(0, +)))).font(.title3.bold())
            }
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Circle().fill(line.color).frame(width: 10, height: 10)
                        Text(line.name)
                        Spacer(minLength: 8)
                        Text(line.litres.map { "~ " + Format.litres($0) } ?? "–").foregroundStyle(.secondary)
                        if price != nil { Text(line.euros.map(Format.roundMoney) ?? "–").fontWeight(.semibold).frame(minWidth: 64, alignment: .trailing) }
                    }
                    .font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
                    // Always two lines, so that the page doesn't jump.
                    Text(line.note).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true).minimumScaleFactor(0.8)
                }
                .accessibilityElement(children: .combine)
            }
            Text("Estimated. Days away are recognized by the house's electricity, from May 2025 on. Their oil is compared with what the house usually needs at home in the same weather. Long times with the boiler off don't count. "
                + (price == nil ? "Enter an oil price in the settings to see euros." : "Euros use the oil price in the settings; the rod's are less its electricity."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .card()
        .onVisibility { isVisible = $0 }
        .task(id: [oil.revision, rod.revision, energy.revision]) {
            let flows = energy.flows, conditions = rod.conditions, history = oil.history, water = rod.history
            let new = await Task.detached(priority: .utility) { HeatingSavings(flows, conditions, oil: history, water: water) }.value
            if !Task.isCancelled { savings = new }
        }
    }

    private var reducedMode: Line {
        let saved = savings.saved(from: range.start, to: range.end)
        let unknown = savings.unknown(from: range.start, to: range.end)
        let gaps = (unknown.unsure > 0 ? ", \(unknown.unsure) unsure" : "") + (unknown.missing > 0 ? ", \(unknown.missing) without data" : "")
        let away = saved?.daysAway ?? 0
        let note = "\(away) \(away == 1 ? "day" : "days") away from October to April\(gaps)." + (saved.map { " Probably \(Format.litres($0.range.lowerBound)) to \(Format.litres($0.range.upperBound))." } ?? "")
        return Line(
            name: "Reduced while away", color: .oil, litres: saved?.litres, euros: saved.flatMap { saved in price.map { $0 * saved.litres } },
            note: note
        )
    }

    private var heatingRod: Line {
        let share = energy.flows.rodCoverage(from: range.start, to: range.end)
        // Litres and euros from the same log, so that they fit together.
        let costs = energy.costs?.sum(from: range.start, to: range.end), sum = energy.flows.sum(from: range.start, to: range.end)
        let wattHours = share > 0.005 && sum.hours > 0 ? sum.amounts.rod : nil
        return Line(
            name: "Heating rod", color: .rod, litres: wattHours.map { $0 / Self.wattHoursPerLitre }, euros: wattHours == nil ? nil : costs.flatMap { $0.hasValues ? $0.rod.saved : nil },
            note: wattHours == nil ? "Not measured in this time." : share < 0.95 ? "Measured for \(Format.percent(share * 100)) of this time. Only that counts here." : "From its measured electricity; the oil it replaced is calculated."
        )
    }

    private var panels: Line {
        let heat = energy.panels.estimate(from: range.start, to: range.end)
        func litres(_ wattHours: Double) -> String { Format.litres(wattHours / Self.wattHoursPerLitre) }
        return Line(
            name: "Solar hot water", color: .solarHeat, litres: heat.map { $0.middle / Self.wattHoursPerLitre }, euros: heat.flatMap { heat in price.map { $0 * heat.middle / Self.wattHoursPerLitre } },
            note: heat.map { "A rough estimate, probably \(litres($0.low)) to \(litres($0.high))." } ?? "No estimate for this time."
        )
    }
}
