import FeynmanCore
import SwiftUI

struct NetworkView: View {
    let home: HomeModel
    @State private var model = NetworkModel()
    @State private var showsSettings = false
    @State private var decoVisit = 0
    @Environment(\.scenePhase) private var scenePhase

    private var router: RouterModel { home.router }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // As high as the gear beside it.
                    Text("Network").font(.title2.bold()).frame(height: 44)
                    NetworkHeadline(diagnosis: model.diagnosis).card()
                    DecoSection(model: home.decos, start: {
                        home.decos.resume()
                        decoVisit += 1
                    }, stop: {
                        decoVisit += 1
                        home.decos.pause()
                    }, openSettings: { showsSettings = true })
                    section("Connection", model.places.filter { !$0.isDevice })
                    RouterSection(model: router, seesDevicesElsewhere: home.decos.hasPassword) { showsSettings = true }
                    if !model.devices.isEmpty { section("Devices", model.devices) }
                    Text("Checked only while this tab is open. The time is how long a device takes to answer.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .pageMargins()
            }
            // On its own, because a redraw can cancel the gesture's task.
            .refreshable { await Task { await router.read(home.hosts, isAsked: true) }.value }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .withoutTitleBar()
            .floatingSettings { showsSettings = true }
            .sheet(isPresented: $showsSettings, onDismiss: {
                decoVisit += 1
                Task { await router.read(home.hosts) }
            }) { SettingsView(model: home) }
        }
        .task(id: LiveVisit(number: decoVisit, isActive: scenePhase != .background)) {
            if scenePhase != .background { await home.decos.run(home) }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await model.run { home.hosts } }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await router.read(home.hosts) }
        }
    }

    private struct LiveVisit: Equatable {
        let number: Int
        let isActive: Bool
    }

    private func section(_ title: String, _ places: [NetworkModel.Place]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            ForEach(Array(places.enumerated()), id: \.element) { index, place in
                if index > 0 { Divider() }
                PlaceRow(place: place, samples: model.samples[place], answered: model.lastAnswers[place.rawValue], moved: model.moves[place.rawValue], hasWiFi: model.hasWiFi)
            }
        }
        .card()
    }
}

private struct NetworkHeadline: View {
    let diagnosis: NetworkDiagnosis

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(color).frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch diagnosis {
        case .checking: "Checking…"
        case .notHome: "You don't seem to be at home"
        case .router: "The router doesn't answer"
        case .internet: "No internet at home"
        case .routerAddress: "No router at this address"
        case .devices(let names): names.count == 1 ? "\(names[0]) doesn't answer" : "\(names.count) devices don't answer"
        case .fine: "Everything answers"
        }
    }

    private var detail: String {
        switch diagnosis {
        case .checking: "This takes a few seconds."
        case .notHome: "None of your devices answers."
        case .router: "Some devices do, so the problem is probably the router or the Wi-Fi."
        case .internet: "The router answers, so the problem is probably its mobile connection."
        case .routerAddress: "The internet works, so the router probably has another address. You can enter it in the settings."
        case .devices(let names): names.count == 1 ? "The internet works." : "\(names.formatted(.list(type: .and))). The internet works."
        case .fine: "No problem found."
        }
    }

    private var icon: String {
        switch diagnosis {
        case .checking: "ellipsis.circle"
        case .notHome: "house.slash"
        case .router: "wifi.exclamationmark"
        case .routerAddress: "questionmark.circle"
        case .internet: "antenna.radiowaves.left.and.right.slash"
        case .devices: "exclamationmark.triangle.fill"
        case .fine: "checkmark.circle.fill"
        }
    }

    private var color: Color {
        switch diagnosis {
        case .checking, .notHome, .routerAddress: .secondary
        case .router, .internet, .devices: .orange
        case .fine: .green
        }
    }
}

private struct PlaceRow: View {
    let place: NetworkModel.Place
    let samples: ProbeSamples?
    let answered: Date?
    let moved: Date?
    let hasWiFi: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color).font(.footnote)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            Text(state).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var isAnswering: Bool? { samples?.isAnswering }
    private var isUnknown: Bool { place == .internet && !hasWiFi }

    private var state: String {
        if isUnknown { return "Not on Wi-Fi" }
        guard let isAnswering else { return "…" }
        guard isAnswering, let time = samples?.median else { return "No answer" }
        return "\(max(1, Int((time * 1000).rounded()))) ms"
    }

    private var note: String? {
        if isAnswering == false { return answered.map { "Last answered \($0.formatted(.relative(presentation: .named)))" } ?? "Hasn't answered yet" }
        // Old news after a week.
        if let moved, moved.timeIntervalSinceNow > -7 * 86400 { return "Found at a new address \(moved.formatted(.relative(presentation: .named)))" }
        return nil
    }

    private var symbol: String {
        isUnknown || isAnswering == nil ? "circle.dotted" : isAnswering == true ? "checkmark.circle.fill" : "xmark.circle.fill"
    }

    private var color: Color { isUnknown || isAnswering == nil ? .secondary : isAnswering == true ? .green : .orange }
}
