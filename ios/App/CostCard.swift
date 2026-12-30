import FeynmanCore
import SwiftUI

/// What the visible stretch of the timeline cost, and what solar and battery saved.
struct CostCard: View {
    let costs: CostSeries
    let model: TimelineModel
    @State private var isVisible = false

    // Nobody sees it follow every step of a drag while it is off the screen, but the chart would stutter.
    private var range: Viewport { isVisible ? model.shown : model.settled }

    var body: some View {
        let sum = costs.sum(from: range.start, to: range.end)
        let cost = sum.hasValues ? sum : nil
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Electricity cost").font(.headline)
                Spacer()
                if cost?.isEstimate == true { Text("Partly or fully estimated").font(.caption).foregroundStyle(.secondary) }
            }
            HStack(spacing: 0) {
                MoneyFigure(name: "Paid", euros: cost?.paid)
                Divider()
                MoneyFigure(name: "Saved", euros: cost?.saved)
                Divider()
                MoneyFigure(name: "Without solar", euros: cost?.withoutSolar)
            }
            .fixedSize(horizontal: false, vertical: true)
            // Every row stays, also without a value, so that the page doesn't jump.
            VStack(spacing: 8) {
                row("Normal price", cost?.normalWattHours, cost?.normal)
                row("Night price", cost?.nightWattHours, cost?.night)
                row("Standing charge", nil, cost?.standing)
                row("Earned by feeding in", nil, cost?.fedIn)
            }
            Text("Saved is the cost without solar and battery, minus what you paid, plus what you earned.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .card()
        .onVisibility { isVisible = $0 }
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

/// Where the car's energy came from in the visible stretch, and what it cost.
struct CarCard: View {
    let costs: CostSeries
    let flows: FlowHistory
    let model: TimelineModel
    @State private var isVisible = false

    // Nobody sees it follow every step of a drag while it is off the screen, but the chart would stutter.
    private var range: Viewport { isVisible ? model.shown : model.settled }

    var body: some View {
        // The car can't be told apart in the daily totals before the log.
        let logStart = flows.totalsEnd ?? -.infinity
        let start = max(range.start, logStart)
        let sum = start < range.end ? costs.sum(from: start, to: range.end) : CostSum()
        let car = sum.hasValues ? sum.car : nil
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Car charging (est.)").font(.headline)
                Spacer()
                Text(Format.energy(car?.wattHours)).font(.title3.bold())
            }
            HStack(spacing: 0) {
                MoneyFigure(name: "Cost", euros: car?.euros)
                Divider()
                MoneyFigure(name: "Per kWh", euros: car?.perKWh)
                Divider()
                MoneyFigure(name: "Saved by solar", euros: car?.savedBySolar)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                source("From solar", .direct, car?.fromSolar, of: car)
                source("From battery", .discharging, car?.fromBattery, of: car)
                source("Grid, night price", .grid.opacity(0.5), car?.fromGridAtNight, of: car)
                source("Grid, normal price", .grid, car?.fromGrid, of: car)
            }
            Text(note(logStart)).font(.caption).foregroundStyle(.secondary).lineLimit(3, reservesSpace: true)
        }
        .monospacedDigit()
        .card()
        .onVisibility { isVisible = $0 }
    }

    private func note(_ logStart: Double) -> String {
        guard range.start >= logStart else {
            return "Known since \(LocalDay(seconds: logStart).text(.dateTime.day().month().year())). Before that there are only daily totals."
        }
        return "Recognized by its steady, large load. Its solar costs what feeding in would have earned. Saved is compared with charging that part at the lowest grid price."
    }

    private func source(_ name: String, _ color: Color, _ wattHours: Double?, of car: CarCost?) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(name)
            Spacer()
            if let wattHours, let car, car.wattHours > 0 { Text(Format.percent(wattHours / car.wattHours * 100)).foregroundStyle(.secondary) }
            Text(Format.energy(wattHours)).fontWeight(.semibold).frame(minWidth: 84, alignment: .trailing)
        }
        .font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}

private struct MoneyFigure: View {
    let name: String
    let euros: Double?

    var body: some View {
        VStack(spacing: 5) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(Format.money(euros)).font(.title3.bold())
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    @ViewBuilder func onVisibility(_ action: @escaping (Bool) -> Void) -> some View {
        if #available(iOS 18, *) {
            onScrollVisibilityChange(threshold: 0.01, action)
        } else {
            onAppear { action(true) }
        }
    }
}
