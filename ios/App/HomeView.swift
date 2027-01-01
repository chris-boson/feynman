import FeynmanCore
import SwiftUI

struct HomeView: View {
    let model: HomeModel
    @State private var showsSettings = false
    @State private var showsCar = false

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
                    ScrollView { content(now, reading: reading).pageMargins() }
                        .refreshable { await model.refresh() }
                } else if let error = model.inverterError {
                    ContentUnavailableView("No connection", systemImage: "wifi.exclamationmark", description: Text(error))
                } else {
                    ProgressView("Connecting…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .withoutTitleBar()
            .floatingSettings { showsSettings = true }
            .sheet(isPresented: $showsSettings) { SettingsView(model: model) }
            .sheet(isPresented: $showsCar) { CarSheet(model: model.car) }
        }
    }

    @ViewBuilder
    private func content(_ now: EnergyNow, reading: Reading<InverterState>) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // Without an answer nothing else would tell it that the values have grown old.
            TimelineView(.periodic(from: .now, by: 5)) { _ in
                let isLive = reading.isCurrent()
                FlowView(
                    now: now, rod: model.rod?.state, rodError: model.rodError, showsRod: !model.hosts.heatingRod.isEmpty, isLive: isLive,
                    car: model.car.isSignedIn ? model.car : nil, openCar: { showsCar = true }
                )
                .overlay(alignment: .topLeading) { LiveMark(at: reading.at, isLive: isLive) }
            }
            .card()
            if let error = model.inverterError {
                Label("Values from \(reading.at.formatted(date: .abbreviated, time: .shortened)). \(error)", systemImage: "wifi.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
            }
            StatisticsView(history: model.history)
        }
    }
}

/// Blinks with every new reading.
private struct LiveMark: View {
    let at: Date
    let isLive: Bool

    private var time: String {
        at.formatted(date: Calendar.current.isDateInToday(at) ? .omitted : .abbreviated, time: .shortened)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Circle().fill(isLive ? .green : .orange).frame(width: 8, height: 8)
                .phaseAnimator([1, 0.25, 1], trigger: at) { dot, opacity in dot.opacity(opacity) } animation: { _ in .easeInOut(duration: 0.3) }
            VStack(alignment: .leading, spacing: 1) {
                Text(isLive ? "Live" : "Not live").fontWeight(.semibold)
                if !isLive { Text(time).monospacedDigit() }
            }
        }
        .font(.caption2).foregroundStyle(.secondary)
        .frame(maxWidth: 100, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct CarSheet: View {
    let model: CarModel

    var body: some View {
        ScrollView { CarView(model: model).padding(.horizontal).padding(.top, 28) }
            .background(Color(.systemGroupedBackground))
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
    }
}

enum CardLayout {
    static let padding: CGFloat = 16
}

extension View {
    /// Narrow, so that the charts get most of the screen.
    func pageMargins() -> some View { padding(.vertical).padding(.horizontal, 10) }

    /// For charts that bring their own room for labels.
    func widerInCard() -> some View { padding(.horizontal, -CardLayout.padding / 2) }

    func card() -> some View {
        padding(CardLayout.padding).frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }
}
