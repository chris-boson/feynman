#if DEBUG
import FeynmanCore
import SwiftUI

/// Lets the build machine point the app at simulated devices and photograph the widgets.
enum DebugLaunch {
    private static let environment = ProcessInfo.processInfo.environment

    static var showsWidgets: Bool { environment["FEYNMAN_SHOW_WIDGETS"] != nil }

    static var showsBlinds: Bool { environment["FEYNMAN_SHOW_BLINDS"] != nil }

    static func seedHosts() {
        guard let host = environment["FEYNMAN_DEVICE_HOST"] else { return }
        SharedStore.shared.save(
            DeviceHosts(inverter: host, password: environment["FEYNMAN_PASSWORD"] ?? "", heatingRod: host, blinds: host)
        )
    }
}

struct WidgetGallery: View {
    @State private var entry = EnergyEntry(date: .now, reading: nil, rod: nil, isStale: false, isConfigured: true, showsRod: true)

    var body: some View {
        VStack(spacing: 24) {
            SmallEnergyView(entry: entry).padding().frame(width: 158, height: 158).background(.background, in: .rect(cornerRadius: 22))
            MediumEnergyView(entry: entry).padding().frame(width: 338, height: 158).background(.background, in: .rect(cornerRadius: 22))
            SmallEnergyView(entry: EnergyEntry(date: .now, reading: entry.reading, rod: entry.rod, isStale: true, isConfigured: true, showsRod: true))
                .padding().frame(width: 158, height: 158).background(.background, in: .rect(cornerRadius: 22))
            RectangularEnergyView(entry: entry).frame(width: 160, height: 72)
            InlineEnergyView(entry: entry)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGray4))
        .task { entry = await EnergyEntry.load(store: .shared) }
    }
}
#endif
