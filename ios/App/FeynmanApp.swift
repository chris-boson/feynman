import FeynmanCore
import SwiftUI

@main
struct FeynmanApp: App {
    @State private var model = HomeModel(store: .shared)
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        DebugLaunch.seedHosts()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if DebugLaunch.showsWidgets { WidgetGallery() } else { home }
            #else
            home
            #endif
        }
    }

    private var home: some View {
        HomeView(model: model)
            // Polling stops in the background; the widget refreshes on its own.
            .task(id: scenePhase) {
                if scenePhase == .active { await model.poll() }
            }
    }
}
