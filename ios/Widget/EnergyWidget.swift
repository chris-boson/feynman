import FeynmanCore
import SwiftUI
import WidgetKit

@main
struct FeynmanWidgets: WidgetBundle {
    var body: some Widget { EnergyWidget() }
}

struct EnergyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "energy", provider: EnergyProvider()) { entry in
            EnergyWidgetView(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Home energy")
        .description("Solar, house and battery.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct EnergyProvider: TimelineProvider {
    func placeholder(in context: Context) -> EnergyEntry { .example }

    func getSnapshot(in context: Context, completion: @escaping (EnergyEntry) -> Void) {
        if context.isPreview { return completion(.example) }
        Task { completion(await .load(store: .shared)) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<EnergyEntry>) -> Void) {
        Task {
            // iOS decides the real pace; its daily budget works out to about every 15 to 60 minutes.
            let next = Date.now.addingTimeInterval(15 * 60)
            completion(Timeline(entries: [await .load(store: .shared)], policy: .after(next)))
        }
    }
}

struct EnergyWidgetView: View {
    let entry: EnergyEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: min(100, max(0, entry.reading?.state.batteryPercent ?? 0)), in: 0...100) {
                Image(systemName: "battery.75percent")
            } currentValueLabel: {
                Text(entry.reading?.state.batteryPercent.map { "\(Int($0.rounded()))" } ?? "–")
            }
            .gaugeStyle(.accessoryCircular)
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label(Format.power(entry.reading?.state.solarW), systemImage: "sun.max.fill")
                Label(Format.power(entry.reading?.state.houseW), systemImage: "house.fill")
                Label(Format.percent(entry.reading?.state.batteryPercent), systemImage: "battery.75percent")
            }
            .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
        case .systemMedium:
            MediumEnergyView(entry: entry)
        default:
            SmallEnergyView(entry: entry)
        }
    }
}
