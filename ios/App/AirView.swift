import FeynmanCore
import SwiftUI

struct AirView: View {
    let home: HomeModel
    @State private var model = AirModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                if let reading = model.reading {
                    ScrollView { AirValues(reading: reading, error: model.error).padding() }
                } else if model.isSearching || !model.hasLooked {
                    ProgressView("Looking for your Awair…")
                } else {
                    missing
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Air")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.run { home.inverter?.isCurrent() == true ? home.hosts.inverter : nil }
        }
    }

    private var missing: some View {
        ContentUnavailableView {
            Label("No Awair found", systemImage: "aqi.medium")
        } description: {
            Text("In the Awair Home app, open Awair+, Awair APIs Beta, Local API, and tap Enable Local API. The iPhone has to be on your home Wi-Fi.")
        } actions: {
            Button("Search again") { model.searchAgain() }.buttonStyle(.borderedProminent)
        }
    }
}

private struct AirValues: View {
    let reading: Reading<AirReading>
    let error: String?

    private struct Value: Identifiable {
        let name: String
        let icon: String
        let text: String
        let rating: AirRating
        var id: String { name }
    }

    var body: some View {
        VStack(spacing: 16) {
            if let error {
                Label("Values from \(reading.at.formatted(date: .abbreviated, time: .shortened)). \(error)", systemImage: "wifi.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
            }
            VStack(spacing: 6) {
                Text("Awair score").font(.subheadline).foregroundStyle(.secondary)
                Text(reading.state.score.map { "\(Int($0))" } ?? "–").font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
                Text(summary).font(.headline).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .card()
            VStack(spacing: 14) {
                ForEach(values) { value in
                    HStack {
                        Image(systemName: value.icon).foregroundStyle(.secondary).frame(width: 28)
                        Text(value.name)
                        Spacer()
                        Text(value.text).fontWeight(.semibold).monospacedDigit()
                        Label(value.rating.name, systemImage: value.rating.icon)
                            .font(.caption).foregroundStyle(value.rating.color).frame(width: 64, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .card()
        }
        .opacity(error == nil ? 1 : 0.6)
    }

    private var values: [Value] {
        let air = reading.state
        return [
            air.co2ppm.map { Value(name: "CO₂", icon: "wind", text: "\(Int($0)) ppm", rating: .co2($0)) },
            air.temperatureC.map { Value(name: "Temperature", icon: "thermometer.medium", text: String(format: "%.1f °C", $0), rating: .temperature($0)) },
            air.humidityPercent.map { Value(name: "Humidity", icon: "humidity", text: "\(Int($0.rounded())) %", rating: .humidity($0)) },
            air.vocPpb.map { Value(name: "Chemicals (VOC)", icon: "flask", text: "\(Int($0)) ppb", rating: .voc($0)) },
            air.fineDust.map { Value(name: "Fine dust (PM2.5)", icon: "aqi.low", text: "\(Int($0)) µg/m³", rating: .fineDust($0)) },
        ].compactMap { $0 }
    }

    private var summary: String {
        guard let worst = values.max(by: { $0.rating < $1.rating }), worst.rating > .good else { return "The air is good" }
        if worst.name == "CO₂" { return worst.rating == .poor ? "Time to open a window" : "Some fresh air would help" }
        return "\(worst.name): \(worst.rating.name.lowercased())"
    }
}

private extension AirRating {
    var name: String {
        switch self {
        case .good: "Good"
        case .fair: "Fair"
        case .poor: "Poor"
        }
    }

    var icon: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .fair: "exclamationmark.circle.fill"
        case .poor: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .good: .green
        case .fair: .orange
        case .poor: .red
        }
    }
}
