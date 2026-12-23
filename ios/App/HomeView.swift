import FeynmanCore
import SwiftUI

struct HomeView: View {
    let model: HomeModel
    @State private var showsSettings = false

    var body: some View {
        NavigationStack {
            Group {
                if !model.hosts.isConfigured {
                    ContentUnavailableView {
                        Label("Connect your inverter", systemImage: "sun.max")
                    } description: {
                        Text("Enter the address of your Kostal inverter to see your home's energy.")
                    } actions: {
                        Button("Set up") { showsSettings = true }.buttonStyle(.borderedProminent)
                    }
                } else if let now = model.now, let reading = model.inverter {
                    ScrollView { content(now, reading: reading).padding() }
                        .refreshable { await model.refresh() }
                } else if let error = model.inverterError {
                    ContentUnavailableView("No connection", systemImage: "wifi.exclamationmark", description: Text(error))
                } else {
                    ProgressView("Connecting…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Energy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Settings", systemImage: "gearshape") { showsSettings = true }
            }
            .sheet(isPresented: $showsSettings) { SettingsView(model: model) }
        }
    }

    @ViewBuilder
    private func content(_ now: EnergyNow, reading: Reading<InverterState>) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(now.sentence).font(.title2.bold())
                if let error = model.inverterError {
                    Label("Values from \(reading.at.formatted(date: .abbreviated, time: .shortened)). \(error)", systemImage: "wifi.exclamationmark")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            FlowView(now: now, rod: model.rod?.state, rodError: model.rodError, showsRod: !model.hosts.heatingRod.isEmpty)
                .opacity(model.inverterError == nil ? 1 : 0.5)
                .card()
            SpareSolarView(now: now)
                .opacity(model.inverterError == nil ? 1 : 0.5)
                .card()
            if let today = reading.state.today, Calendar.current.isDateInToday(reading.at) {
                TodayView(stats: today).card()
            }
        }
    }
}

private struct SpareSolarView: View {
    let now: EnergyNow

    var body: some View {
        let scale = now.carMinChargeW * 1.5
        VStack(alignment: .leading, spacing: 8) {
            Text("Spare solar for the car").font(.subheadline).foregroundStyle(.secondary)
            Text(Format.power(now.spareSolarW)).font(.title.bold()).monospacedDigit()
            Text(detail).font(.subheadline)
            ProgressView(value: min(now.spareSolarW ?? 0, scale), total: scale)
                .tint(now.enoughForCar ? .green : .yellow)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        guard let spare = now.spareSolarW else { return "No solar value" }
        let minimum = Format.power(now.carMinChargeW)
        return now.enoughForCar ? "Enough for the car's \(minimum) minimum"
            : "\(Format.power(now.carMinChargeW - spare)) short of the car's \(minimum) minimum"
    }
}

private struct TodayView: View {
    let stats: EnergyStats

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Today").font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), spacing: 14) {
                item("Solar", Format.energy(stats.solarWh))
                item("House", Format.energy(stats.houseWh))
                item("Bought", Format.energy(stats.boughtWh))
                item("Fed in", Format.energy(stats.fedInWh))
                item("Battery in", Format.energy(stats.batteryInWh))
                item("Battery out", Format.energy(stats.batteryOutWh))
                item("Self-sufficient", Format.percent(stats.selfSufficiencyPercent))
            }
        }
    }

    private func item(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func card() -> some View {
        padding().frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }
}
