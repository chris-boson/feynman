import FeynmanCore
import SwiftUI

/// What the visible stretch of the timeline cost, and what solar and battery saved.
struct CostCard: View {
    let costs: CostSeries
    let flows: FlowHistory
    let model: TimelineModel

    var body: some View {
        let sum = costs.sum(from: model.shown.start, to: model.shown.end)
        let cost = sum.hasValues ? sum : nil
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Electricity cost").font(.headline)
                Spacer()
                if cost?.isEstimate == true { Text("Partly or fully estimated").font(.caption).foregroundStyle(.secondary) }
            }
            HStack(spacing: 0) {
                figure("Paid", cost?.paid)
                Divider()
                figure("Saved", cost?.saved)
                Divider()
                figure("Without solar", cost?.withoutSolar)
            }
            .fixedSize(horizontal: false, vertical: true)
            // Every row stays, also without a value, so that the page doesn't jump.
            VStack(spacing: 8) {
                row("Normal price", cost?.normalWattHours, cost?.normal)
                row("Night price", cost?.nightWattHours, cost?.night)
                row("Standing charge", nil, cost?.standing)
                row("Earned by feeding in", nil, cost?.fedIn)
                Divider()
                let car = flows.hasOnlyTotals(at: model.shown.start) ? nil : cost
                row("Car (est.)", car?.carWattHours, car?.car)
            }
            Text("Saved is the cost without solar and battery, minus what you paid, plus what you earned. The car's solar counts as much as it would have earned.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .card()
    }

    private func figure(_ name: String, _ euros: Double?) -> some View {
        VStack(spacing: 5) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(Format.money(euros)).font(.title3.bold())
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func row(_ name: String, _ wattHours: Double?, _ euros: Double?) -> some View {
        HStack {
            Text(name)
            if let wattHours { Text(Format.energy(wattHours)).foregroundStyle(.secondary) }
            Spacer()
            Text(Format.money(euros)).fontWeight(.semibold)
        }
        .font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}
