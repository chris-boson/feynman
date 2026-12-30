import FeynmanCore
import SwiftUI

struct AirView: View {
    let home: HomeModel
    @State private var model = AirModel()
    @State private var history = AirHistoryModel()
    @State private var showsSettings = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                if model.reading != nil || history.levels.first != nil || !history.isHome {
                    let reading = history.isHome ? model.reading : history.remote
                    ScrollView {
                        VStack(spacing: 24) {
                            // The past values are also there away from home.
                            if let reading {
                                AirValues(reading: reading, error: history.isHome ? model.error : history.remoteError, hasMenu: history.monitors.count > 1) { history.show(only: $0) }
                            } else if !history.isHome {
                                if let error = history.remoteError { Text(error).foregroundStyle(.secondary) } else { ProgressView() }
                            }
                            AirHistoryView(history: history, span: Self.firstSpan) { showsSettings = true }
                        }
                        .padding()
                        .padding(.top, reading == nil ? FloatingControls.height : 0)
                    }
                } else if model.isSearching || !model.hasLooked {
                    ProgressView("Looking for your Awair…")
                } else {
                    missing
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .withoutTitleBar()
            .floatingSettings { showsSettings = true }
            .overlay(alignment: .topLeading) {
                if history.monitors.count > 1 { AirMonitorMenu(history: history).padding(FloatingControls.margin) }
            }
            .sheet(isPresented: $showsSettings) { SettingsView(model: home) }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.run { home.inverter?.isCurrent() == true ? home.hosts.inverter : nil }
        }
        // Starts again after the settings, because the token may be new.
        .task(id: loading) {
            if loading.isActive { await history.run() }
        }
        .task(id: loading) {
            if loading.isActive { await history.followRemote() }
        }
    }

    private struct Loading: Equatable {
        let isActive: Bool
        let monitor: String
    }

    private var loading: Loading { Loading(isActive: scenePhase == .active && !showsSettings, monitor: history.monitor) }

    private static var firstSpan: StatisticsSpan {
        #if DEBUG
        DebugLaunch.airSpan ?? .day
        #else
        .day
        #endif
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

/// A view of its own, because values that arrive while the menu is open would build it anew and swallow the tap.
private struct AirMonitorMenu: View {
    let history: AirHistoryModel

    var body: some View {
        Menu {
            Picker("Awair", selection: Binding { history.monitor } set: { history.choose($0) }) {
                ForEach(history.monitors) { Text($0.label).tag($0.id) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(history.monitors.first { $0.id == history.monitor }?.label ?? "Air").font(.subheadline.weight(.semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .padding(.horizontal, 12).frame(height: 44)
            .background(.regularMaterial, in: .capsule)
            // The summary is beside it on the same card.
            .frame(maxWidth: FloatingControls.menuWidth, alignment: .leading)
        }
        .accessibilityHint("Switches between your Awair monitors")
    }
}

private struct AirValues: View {
    let reading: Reading<AirReading>
    let error: String?
    /// The monitors' menu floats over the card's corner.
    let hasMenu: Bool
    let choose: (AirMetric) -> Void

    private struct Value: Identifiable {
        let metric: AirMetric
        let value: Double
        var rating: AirRating { metric.rating(value) }
        var id: AirMetric { metric }
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 14) {
                Text(summary).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .padding(.leading, hasMenu ? FloatingControls.menuWidth : 44).padding(.trailing, 44)
                    // On one line with the floating controls.
                    .padding(.top, -10)
                ForEach(values) { value in
                    HStack {
                        Image(systemName: value.metric.icon).foregroundStyle(.secondary).frame(width: 28)
                        Text(value.metric.name)
                        Spacer()
                        Text(value.metric.text(value.value)).fontWeight(.semibold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        Label(value.rating.name, systemImage: value.rating.icon)
                            .font(.caption).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(value.rating.color).frame(width: 64, alignment: .leading)
                    }
                    .contentShape(.rect)
                    .onTapGesture { choose(value.metric) }
                    .accessibilityElement(children: .combine)
                }
            }
            .card()
            if let error {
                Label("Values from \(reading.at.formatted(date: .abbreviated, time: .shortened)). \(error)", systemImage: "wifi.exclamationmark")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
        .opacity(error == nil ? 1 : 0.6)
    }

    private var values: [Value] {
        AirMetric.allCases.compactMap { metric in
            metric.value(in: reading.state).map { Value(metric: metric, value: $0) }
        }
    }

    private var summary: String {
        guard let worst = values.filter({ $0.metric != .score }).max(by: { $0.rating < $1.rating }), worst.rating > .good else { return "The air is good" }
        if worst.metric == .co2 { return worst.rating == .poor ? "Time to open a window" : "Some fresh air would help" }
        return "\(worst.metric.name): \(worst.rating.name.lowercased())"
    }
}
