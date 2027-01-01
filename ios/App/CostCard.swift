import Charts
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
                Text("Energy cost").font(.headline)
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
            Text("Without solar, the house would buy all of its electricity and burn oil instead of using the heating rod. Saved is that, minus what you paid, plus what you earned.")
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

/// What the heating rod used in the visible stretch, and the oil that it replaced.
struct RodCard: View {
    let costs: CostSeries
    let flows: FlowHistory
    let model: TimelineModel
    @State private var isVisible = false

    // Nobody sees it follow every step of a drag while it is off the screen, but the chart would stutter.
    private var range: Viewport { isVisible ? model.shown : model.settled }

    var body: some View {
        let share = flows.rodCoverage(from: range.start, to: range.end)
        let sum = costs.sum(from: range.start, to: range.end)
        let rod = share > 0 && sum.hasValues ? sum.rod : nil
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Heating rod instead of oil").font(.headline)
                Spacer()
                Text(Format.energy(rod?.wattHours)).font(.title3.bold())
            }
            HStack(spacing: 0) {
                MoneyFigure(name: "Oil saved", euros: rod?.oil)
                Divider()
                MoneyFigure(name: "Electricity", euros: rod?.electricity)
                Divider()
                MoneyFigure(name: "Saved", euros: rod?.saved)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                SourceRow(name: "Solar", color: .direct, wattHours: rod?.fromSolar, total: rod?.wattHours)
                SourceRow(name: "Battery", color: .discharging, wattHours: rod?.fromBattery, total: rod?.wattHours)
                SourceRow(name: "Grid", color: .grid, wattHours: rod?.fromGrid, total: rod?.wattHours)
            }
            Text(note(share, rod)).font(.caption).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .card()
        .onVisibility { isVisible = $0 }
    }

    private func note(_ share: Double, _ rod: RodCost?) -> String {
        guard let rod, share > 0 else { return "The rod wasn't measured in this time, so its electricity is part of the house." }
        let litres = "About \(Int(rod.litres.rounded())) litres of oil. Its solar costs what feeding in would have earned."
        return share < 0.95 ? "Measured for \(Format.percent(share * 100)) of this time. The rest is part of the house. " + litres : litres
    }
}

/// What the battery saved in the visible stretch, and how much it holds over the years.
struct BatteryCard: View {
    let costs: CostSeries
    let capacity: BatteryCapacity
    let model: TimelineModel
    @State private var isVisible = false

    // Nobody sees it follow every step of a drag while it is off the screen, but the chart would stutter.
    private var range: Viewport { isVisible ? model.shown : model.settled }

    var body: some View {
        let sum = costs.sum(from: range.start, to: range.end)
        let battery = sum.hasValues ? sum.battery : nil
        let estimate = capacity.estimate(from: range.start, to: range.end)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Battery").font(.headline)
                Spacer()
                if sum.isEstimate { Text("Partly or fully estimated").font(.caption).foregroundStyle(.secondary) }
            }
            HStack(spacing: 0) {
                MoneyFigure(name: "Saved", euros: battery?.saved)
                Divider()
                Figure(name: "Full charges", value: cycles(battery, estimate?.wattHours))
                Divider()
                // A few days say more about how full it was than about its losses.
                Figure(name: "Given back", value: Format.percent(range.span >= 27 * 86400 ? battery?.efficiency : nil))
            }
            .fixedSize(horizontal: false, vertical: true)
            Text("Saved is the grid power and oil it replaced, minus what its charge would have earned or cost.")
                .font(.caption).foregroundStyle(.secondary)
            if !capacity.discharges.isEmpty { capacityView(estimate) }
        }
        .monospacedDigit()
        .card()
        .onVisibility { isVisible = $0 }
    }

    private func cycles(_ battery: BatterySaving?, _ usable: Double?) -> String {
        guard let battery, let usable else { return "–" }
        return (battery.charged / usable).formatted(.number.precision(.fractionLength(battery.charged < 10 * usable ? 1 : 0)))
    }

    private func capacityView(_ estimate: BatteryCapacity.Estimate?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text("Capacity (est.)").font(.subheadline)
                Spacer()
                Text("\(Format.percent(estimate.map { $0.wattHours / $0.whenNew * 100 })) of new").font(.subheadline).foregroundStyle(.secondary)
                Text(Format.energy(estimate?.wattHours)).font(.title3.bold())
            }
            Text(source(estimate)).font(.caption).foregroundStyle(.secondary)
            Chart {
                if let shown {
                    RectangleMark(xStart: .value("From", shown.lowerBound), xEnd: .value("To", shown.upperBound))
                        .foregroundStyle(Color.primary.opacity(0.08))
                }
                ForEach(Array(capacity.assumed.enumerated()), id: \.offset) { index, line in
                    ForEach(line, id: \.time) { one in
                        LineMark(
                            x: .value("Day", Date(timeIntervalSince1970: one.time)), y: .value("kWh", one.wattHours / 1000),
                            series: .value("Line", "Assumed \(index)")
                        )
                        .foregroundStyle(Color.discharging).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                    }
                }
                ForEach(capacity.discharges, id: \.time) { one in
                    PointMark(x: .value("Day", Date(timeIntervalSince1970: one.time)), y: .value("kWh", one.wattHours / 1000))
                        .foregroundStyle(Color.discharging.opacity(0.45)).symbolSize(30)
                }
                ForEach(capacity.trend, id: \.time) { one in
                    LineMark(
                        x: .value("Day", Date(timeIntervalSince1970: one.time)), y: .value("kWh", one.wattHours / 1000),
                        series: .value("Line", "Measured")
                    )
                        .foregroundStyle(Color.discharging).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            // Otherwise the last date has no room to the right of its line.
            .chartXScale(range: .plotDimension(endPadding: 36))
            .chartYAxisLabel("kWh")
            .frame(height: 150)
            .widerInCard()
            .accessibilityLabel("Battery capacity since \(first)")
            Text("Each dot is one time from full to nearly empty, scaled to 100 %. The line is the middle of five. The dashed part before \(first) isn't measured: it assumes 2.56 kWh a module, the third one since October 2023, and even ageing.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func source(_ estimate: BatteryCapacity.Estimate?) -> String {
        guard let estimate else { return "No battery in this time" }
        return switch estimate.count {
        case _ where estimate.isPartlyAssumed: estimate.count == 0 ? "Assumed from the size of the modules, not measured" : "Partly assumed, with \(estimate.count) full runs in this time"
        case 0: "Interpolated, without a full run in this time"
        case 1: "From the trend, with 1 full run in this time"
        default: "From the trend, with \(estimate.count) full runs in this time"
        }
    }

    /// The part of the chart that the timeline shows, never too narrow to see.
    private var shown: ClosedRange<Date>? {
        guard let first = capacity.assumed.first?.first?.time ?? capacity.discharges.first?.time, let last = capacity.discharges.last?.time, last > first, range.end > first else { return nil }
        let least = (last - first) / 100
        let start = min(max(range.start, first), last - least)
        return Date(timeIntervalSince1970: start)...Date(timeIntervalSince1970: max(start + least, min(range.end, last)))
    }

    private var first: String { LocalDay(seconds: capacity.discharges.first?.time ?? 0).text(.dateTime.month(.wide).year()) }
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
                SourceRow(name: "From solar", color: .direct, wattHours: car?.fromSolar, total: car?.wattHours)
                SourceRow(name: "From battery", color: .discharging, wattHours: car?.fromBattery, total: car?.wattHours)
                SourceRow(name: "Grid, night price", color: .grid.opacity(0.5), wattHours: car?.fromGridAtNight, total: car?.wattHours)
                SourceRow(name: "Grid, normal price", color: .grid, wattHours: car?.fromGrid, total: car?.wattHours)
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

}

private struct SourceRow: View {
    let name: String
    let color: Color
    let wattHours: Double?
    let total: Double?

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(name)
            Spacer()
            if let wattHours, let total, total > 0 { Text(Format.percent(wattHours / total * 100)).foregroundStyle(.secondary) }
            Text(Format.energy(wattHours)).fontWeight(.semibold).frame(minWidth: 84, alignment: .trailing)
        }
        .font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}

private struct MoneyFigure: View {
    let name: String
    let euros: Double?

    var body: some View { Figure(name: name, value: Format.money(euros)) }
}

private struct Figure: View {
    let name: String
    let value: String

    var body: some View {
        VStack(spacing: 5) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title3.bold())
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
