import FeynmanCore
import SwiftUI

struct SmallEnergyView: View {
    let entry: EnergyEntry

    var body: some View {
        if let reading = entry.reading {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    BatteryRing(state: reading.state).frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        // Leaves room for the refresh button.
                        ReadingAge(entry: entry, reading: reading).padding(.trailing, 16)
                        BatteryPower(state: reading.state)
                        if entry.showsRod { WaterTemperature(rod: entry.rod) }
                    }
                }
                Spacer(minLength: 0)
                PowerRow(icon: "sun.max.fill", color: .orange, name: "Solar", watts: reading.state.solarW, font: .footnote)
                PowerRow(icon: "house.fill", color: .primary, name: "House", watts: reading.state.houseW, font: .footnote)
                if entry.showsRod { PowerRow(icon: "drop.fill", color: .red, name: "Rod", watts: entry.rod?.powerW, font: .footnote) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .opacity(entry.isStale ? 0.85 : 1)
            .overlay(alignment: .topTrailing) {
                RefreshButton { RefreshIcon().frame(width: 44, height: 44, alignment: .topTrailing) }
            }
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
                VStack(spacing: 0) {
                    BatteryRing(state: reading.state).frame(width: 78, height: 78)
                    RefreshButton {
                        HStack(spacing: 5) {
                            ReadingAge(entry: entry, reading: reading)
                            RefreshIcon()
                        }
                        .frame(width: 78, height: 36)
                    }
                    .accessibilityHint("Read at \(reading.at.formatted(date: .omitted, time: .shortened))")
                }
                VStack(spacing: 6) {
                    PowerRow(icon: "sun.max.fill", color: .orange, name: "Solar", watts: reading.state.solarW)
                    PowerRow(icon: "house.fill", color: .primary, name: "House", watts: reading.state.houseW)
                    PowerRow(icon: "bolt.fill", color: .blue, name: gridName(now.grid), watts: reading.state.gridW)
                    PowerRow(icon: "battery.75percent", color: .green, name: batteryName(now.battery), watts: reading.state.batteryW)
                    if entry.showsRod {
                        PowerRow(icon: "drop.fill", color: .red, name: "Rod, water \(Format.temperature(entry.rod?.waterTempC))", watts: entry.rod?.powerW)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(entry.isStale ? 0.85 : 1)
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

/// Lock Screen, next to the clock.
struct RectangularEnergyView: View {
    let entry: EnergyEntry

    var body: some View {
        let state = entry.reading?.state
        VStack(alignment: .leading) {
            HStack(spacing: 8) {
                Label(Format.power(state?.solarW, decimals: 1), systemImage: "sun.max.fill")
                Label(Format.power(state?.houseW, decimals: 1), systemImage: "house.fill")
            }
            Label(Format.percent(state?.batteryPercent), systemImage: "battery.75percent")
            if entry.showsRod {
                Label("\(Format.power(entry.rod?.powerW, decimals: 1)), \(Format.temperature(entry.rod?.waterTempC))", systemImage: "drop.fill")
            }
        }
        .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One line above the clock. iOS shows only one image and one text there.
struct InlineEnergyView: View {
    let entry: EnergyEntry

    var body: some View {
        let state = entry.reading?.state
        Label("\(Format.power(state?.solarW, decimals: 1)) · \(Format.percent(state?.batteryPercent))", systemImage: "sun.max.fill")
    }
}

private struct BatteryPower: View {
    let state: InverterState

    var body: some View {
        let direction = EnergyNow(inverter: state, rodW: nil).battery
        let power = Format.power(state.batteryW, decimals: 1)
        Group {
            switch direction {
            case .charging:
                Label { Text(power) } icon: { Image(systemName: "arrow.up").foregroundStyle(.green) }.accessibilityLabel("Battery charging with \(power)")
            case .discharging:
                Label { Text(power) } icon: { Image(systemName: "arrow.down").foregroundStyle(.orange) }.accessibilityLabel("Battery discharging with \(power)")
            case .idle:
                Text(state.batteryW == nil ? "–" : "idle").foregroundStyle(.primary.opacity(0.8)).accessibilityLabel("Battery idle")
            }
        }
        .labelStyle(.titleAndIcon)
        .font(.caption.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }
}

private struct WaterTemperature: View {
    let rod: HeatingRodState?

    var body: some View {
        Label(Format.temperature(rod?.waterTempC), systemImage: "thermometer.medium")
            .labelStyle(.titleAndIcon)
            .font(.caption2).foregroundStyle(.primary.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityLabel("Water \(Format.temperature(rod?.waterTempC))")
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
    var font = Font.subheadline

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 18)
            Text(name).foregroundStyle(.primary.opacity(0.8))
            Spacer(minLength: 2)
            Text(Format.power(watts, decimals: 1)).fontWeight(.semibold).monospacedDigit().layoutPriority(1).invalidatableContent()
        }
        .font(font).lineLimit(1).minimumScaleFactor(0.7)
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
        .font(.caption2).foregroundStyle(.primary.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.8)
        // Dims until the new values are there, so that a tap on refresh shows.
        .invalidatableContent()
    }

    private var isToday: Bool { Calendar.current.isDate(reading.at, inSameDayAs: entry.date) }
}

struct NoReadingView: View {
    let entry: EnergyEntry

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: entry.isConfigured ? "wifi.exclamationmark" : "sun.max").font(.title2)
            Text(entry.isConfigured ? "Inverter not reachable" : "Open Feynman to connect").font(.caption)
            if entry.isConfigured {
                RefreshButton { RefreshIcon().frame(width: 44, height: 32) }
            }
        }
        .multilineTextAlignment(.center).foregroundStyle(.primary.opacity(0.8))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
