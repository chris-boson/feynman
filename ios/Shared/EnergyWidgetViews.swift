import FeynmanCore
import SwiftUI

struct SmallEnergyView: View {
    let entry: EnergyEntry

    var body: some View {
        if let reading = entry.reading {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    BatteryRing(state: reading.state).frame(width: 48, height: 48)
                    ReadingAge(entry: entry, reading: reading)
                }
                Spacer(minLength: 0)
                PowerRow(icon: "sun.max.fill", color: .orange, name: "Solar", watts: reading.state.solarW)
                PowerRow(icon: "house.fill", color: .secondary, name: "House", watts: reading.state.houseW)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .opacity(entry.isStale ? 0.6 : 1)
        } else {
            NoReadingView(entry: entry)
        }
    }
}

struct MediumEnergyView: View {
    let entry: EnergyEntry

    var body: some View {
        if let reading = entry.reading {
            let now = EnergyNow(inverter: reading.state, rodW: nil)
            HStack(spacing: 20) {
                VStack(spacing: 8) {
                    BatteryRing(state: reading.state).frame(width: 78, height: 78)
                    ReadingAge(entry: entry, reading: reading)
                }
                VStack(spacing: 10) {
                    PowerRow(icon: "sun.max.fill", color: .orange, name: "Solar", watts: reading.state.solarW)
                    PowerRow(icon: "house.fill", color: .secondary, name: "House", watts: reading.state.houseW)
                    PowerRow(icon: "bolt.fill", color: .blue, name: gridName(now.grid), watts: reading.state.gridW)
                    PowerRow(icon: "battery.75percent", color: .green, name: batteryName(now.battery), watts: reading.state.batteryW)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(entry.isStale ? 0.6 : 1)
        } else {
            NoReadingView(entry: entry)
        }
    }

    private func gridName(_ direction: GridDirection) -> String {
        switch direction {
        case .importing: "Buying"
        case .exporting: "Feeding in"
        case .idle: "Grid"
        }
    }

    private func batteryName(_ direction: BatteryDirection) -> String {
        switch direction {
        case .charging: "Charging"
        case .discharging: "Discharging"
        case .idle: "Battery"
        }
    }
}

struct BatteryRing: View {
    let state: InverterState

    var body: some View {
        let percent = state.batteryPercent
        ZStack {
            Circle().stroke(.green.opacity(0.2), lineWidth: 6)
            Circle().trim(from: 0, to: min(1, max(0, (percent ?? 0) / 100)))
                .stroke(.green, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(Format.percent(percent)).font(.system(.callout, design: .rounded).bold())
                .monospacedDigit().minimumScaleFactor(0.5).lineLimit(1).padding(8)
        }
        .padding(3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(Format.percent(percent))")
    }
}

private struct PowerRow: View {
    let icon: String
    let color: Color
    let name: String
    let watts: Double?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 18)
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Text(Format.power(watts)).fontWeight(.semibold).monospacedDigit().layoutPriority(1)
        }
        .font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

/// A widget can be up to an hour old, so it always says when it was read.
private struct ReadingAge: View {
    let entry: EnergyEntry
    let reading: Reading<InverterState>

    var body: some View {
        HStack(spacing: 3) {
            if entry.isStale { Image(systemName: "wifi.exclamationmark").accessibilityLabel("Inverter not reachable") }
            Text(reading.at, format: isToday ? .dateTime.hour().minute() : .dateTime.day().month())
        }
        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }

    private var isToday: Bool { Calendar.current.isDate(reading.at, inSameDayAs: entry.date) }
}

struct NoReadingView: View {
    let entry: EnergyEntry

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: entry.isConfigured ? "wifi.exclamationmark" : "sun.max").font(.title2)
            Text(entry.isConfigured ? "Inverter not reachable" : "Open Feynman to connect").font(.caption)
        }
        .multilineTextAlignment(.center).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
