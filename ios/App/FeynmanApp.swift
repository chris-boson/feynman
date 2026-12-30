import FeynmanCore
import SwiftUI

@main
struct FeynmanApp: App {
    private enum Tab { case energy, blinds, air, heating }

    @State private var model: HomeModel
    @State private var tab = Tab.energy
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        DebugLaunch.seedHosts()
        #endif
        if let config = HomeConfig.bundled() {
            SharedStore.shared.prefill(config.hosts)
            if let prices = config.prices { SharedStore.shared.prefill(prices) }
        }
        _model = State(initialValue: HomeModel(store: .shared))
        #if DEBUG
        if DebugLaunch.showsBlinds { _tab = State(initialValue: .blinds) }
        if DebugLaunch.showsHeating { _tab = State(initialValue: .heating) }
        if DebugLaunch.showsAir { _tab = State(initialValue: .air) }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if DebugLaunch.showsWidgets {
                WidgetGallery()
            } else if let span = DebugLaunch.statisticsSpan {
                StatisticsGallery(history: model.history, span: span)
            } else {
                home
            }
            #else
            home
            #endif
        }
    }

    private var home: some View {
        TabView(selection: $tab) {
            HomeView(model: model).tabItem { Label("Energy", systemImage: "bolt.fill") }.tag(Tab.energy)
            AirView(home: model).tabItem { Label("Air", systemImage: "aqi.medium") }.tag(Tab.air)
            HeatingView(oil: model.oil, rod: model.rodHistory).tabItem { Label("Heating", systemImage: "flame") }.tag(Tab.heating)
            if !model.hosts.blinds.isEmpty {
                BlindsView(host: model.hosts.blinds)
                    .tabItem { Label("Blinds", systemImage: "blinds.horizontal.closed") }.tag(Tab.blinds)
            }
        }
            // Polling stops in the background; the widget refreshes on its own.
            .task(id: scenePhase) {
                if scenePhase == .active { await model.poll() }
            }
            .task(id: scenePhase) {
                if scenePhase == .active, model.hosts.isConfigured { await model.history.run() }
            }
            .task(id: scenePhase) {
                if scenePhase == .active { await model.backup.run(model.history, model.oil) }
            }
            .task(id: scenePhase) {
                if scenePhase == .active { await model.car.run() }
            }
    }
}
