import FeynmanCore
import SwiftUI

@main
struct FeynmanApp: App {
    @State private var model: HomeModel
    @State private var tab = HomeTab.energy
    @State private var frame = SharedFrame()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        DebugLaunch.seedHosts()
        #endif
        if let config = HomeConfig.bundled() {
            SharedStore.shared.prefill(config.hosts)
            if let prices = config.prices { SharedStore.shared.prefill(prices) }
            if let client = config.viessmannClient, SharedStore.shared.boilerClientID.isEmpty { SharedStore.shared.boilerClientID = client }
        }
        _model = State(initialValue: HomeModel(store: .shared))
        #if DEBUG
        if DebugLaunch.showsBlinds { _tab = State(initialValue: .blinds) }
        if DebugLaunch.showsHeating { _tab = State(initialValue: .heating) }
        if DebugLaunch.showsNetwork { _tab = State(initialValue: .network) }
        if DebugLaunch.showsAir { _tab = State(initialValue: .air) }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if DebugLaunch.showsWidgets {
                WidgetGallery()
            } else if let span = DebugLaunch.statisticsSpan {
                StatisticsGallery(history: model.history, rod: model.rodHistory, span: span)
            } else {
                home
            }
            #else
            home
            #endif
        }
    }

    private var pages: [PagedTabs.Page] {
        var pages = [
            PagedTabs.Page(.energy, "Energy", "bolt.fill", HomeView(model: model).environment(frame)),
            PagedTabs.Page(.heating, "Heating", "flame.fill", heating.environment(frame)),
            PagedTabs.Page(.air, "Air", "aqi.medium", AirView(home: model).environment(frame)),
        ]
        if !model.hosts.blinds.isEmpty {
            pages.append(PagedTabs.Page(.blinds, "Blinds", "blinds.horizontal.closed", BlindsView(host: model.hosts.blinds, weather: model.weather).environment(frame)))
        }
        pages.append(PagedTabs.Page(.network, "Network", "wifi.router", NetworkView(home: model)))
        return pages
    }

    @ViewBuilder private var heating: some View {
        let view = HeatingView(boiler: model.boiler, oil: model.oil, rod: model.rodHistory, energy: model.history)
        #if DEBUG
        if DebugLaunch.scroll > 0 { view.defaultScrollAnchor(UnitPoint(x: 0.5, y: DebugLaunch.scroll)) } else { view }
        #else
        view
        #endif
    }

    private var home: some View {
        PagedTabs(pages: pages, selection: $tab)
            .ignoresSafeArea()
            // Polling stops in the background; the widget refreshes on its own.
            .task(id: scenePhase) {
                if scenePhase == .active { await model.poll() }
            }
            .task(id: scenePhase) {
                if scenePhase == .active, model.hosts.isConfigured { await model.history.run() }
            }
            .task(id: scenePhase) {
                if scenePhase == .active { await model.backup.run(model) }
            }
            .task(id: scenePhase) {
                if scenePhase == .active { await model.car.run() }
            }
            // Whatever tab is open, because these values are kept nowhere else.
            .task(id: scenePhase) {
                if scenePhase == .active { await model.boiler.run() }
            }
            .task(id: scenePhase) {
                if scenePhase == .active { await model.rodHistory.run() }
            }
            .task(id: model.rodHistory.revision) { await model.history.use(model.rodHistory.history) }
            .task(id: [model.history.revision, model.weather.archiveRevision]) { await model.rodHistory.use(model.history.flows, model.weather.archived) }
            // The heating needs the temperature outside for years back.
            .task(id: scenePhase) {
                if scenePhase == .active { await model.weather.loadArchive(since: await model.rodHistory.start) }
            }
    }
}
