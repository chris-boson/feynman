import Charts
import FeynmanCore
import SwiftUI

struct HeatingView: View {
    let boiler: BoilerModel
    let oil: OilModel
    let rod: RodModel
    @State private var edited: OilEntry?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                if oil.log.entries.isEmpty, oil.error == nil, !boiler.isSignedIn {
                    ContentUnavailableView {
                        Label("No oil readings yet", systemImage: "flame")
                    } description: {
                        Text("Enter what the oil meter says. From the second reading on, the app shows how much you use.")
                    } actions: {
                        Button("Add a reading") { add(.reading) }.buttonStyle(.borderedProminent)
                    }
                } else {
                    ScrollView { content.padding() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Heating")
            .withoutTitleBar()
            .sheet(item: $edited) { OilEntryView(oil: oil, entry: $0) }
        }
        // Only while this tab is on the screen.
        .task(id: scenePhase) { if scenePhase == .active { await rod.run() } }
        .task(id: scenePhase) { if scenePhase == .active { await boiler.run() } }
    }

    private func add(_ kind: OilEntry.Kind) { edited = OilEntry(day: LocalDay(.now), kind: kind, litres: 0) }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if boiler.isSignedIn { BoilerView(model: boiler) }
            if let error = oil.error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange) }
            OilSummary(history: oil.history, add: add)
            HeatingTimelineView(oil: oil, rod: rod)
            HeatingYearsView(years: oil.history.years).card()
            NavigationLink {
                OilEntriesView(oil: oil)
            } label: {
                HStack {
                    Text("All entries")
                    Spacer()
                    Text("\(oil.log.entries.count)").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
            }
            .card()
        }
    }
}

private struct OilSummary: View {
    let history: OilHistory
    let add: (OilEntry.Kind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 0) {
                figure("In the tank", Format.litres(history.level))
                Divider()
                figure("Since July", Format.litres(history.thisYear?.now.litres))
                Divider()
                figure("A year earlier", Format.litres(history.thisYear?.before))
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let last = history.last {
                    Text("Last reading \(last.text(.dateTime.day().month().year()))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("Meter reading", systemImage: "gauge") { add(.reading) }
                    Button("Oil delivery", systemImage: "truck.box") { add(.delivery) }
                    Button("Level in the tank", systemImage: "cylinder.split.1x2") { add(.level) }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(.bordered).controlSize(.small)
            }
            if history.level == nil {
                Text("Enter the level in the tank once with the Add button, and the app keeps track of it.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private func figure(_ name: String, _ value: String) -> some View {
        VStack(spacing: 5) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4).frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct HeatingYearsView: View {
    let years: [HeatingYear]
    @State private var selected: String?

    /// Only some of many fit, and at the edges they would be cut off.
    private var labels: [String] {
        guard years.count > 6 else { return years.map(\.name) }
        return years.indices.filter { $0 > 0 && ($0 - years.count + 2) % 4 == 0 }.map { years[$0].name }
    }

    private var title: some View { Text("Heating years").font(.headline) }

    private func value(_ year: HeatingYear) -> some View {
        Text("\(year.name): \(Format.litres(year.litres))\(year.isComplete ? "" : ", not complete")").font(.subheadline).monospacedDigit()
    }

    var body: some View {
        let shown = years.first { $0.name == selected } ?? years.last
        VStack(alignment: .leading, spacing: 12) {
            // Large text doesn't fit beside the title.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title
                    Spacer()
                    if let shown { value(shown) }
                }
                .lineLimit(1)
                VStack(alignment: .leading, spacing: 4) {
                    title
                    if let shown { value(shown) }
                }
            }
            Chart(years) { year in
                BarMark(x: .value("Year", year.name), y: .value("Litres", year.litres))
                    .foregroundStyle(Color.oil.opacity(year.isComplete ? 1 : 0.45))
            }
            .chartXSelection(value: $selected)
            // By itself, the selection only follows a long press inside a scroll view.
            .chartGesture { chart in SpatialTapGesture().onEnded { chart.selectXValue(at: $0.location.x) } }
            .chartXAxis {
                AxisMarks(values: labels) { value in
                    AxisValueLabel(centered: true, collisionResolution: .disabled) {
                        // A label only gets the width of its bar, and would wrap in there.
                        Text(value.as(String.self) ?? "").font(.caption2).lineLimit(1).fixedSize()
                    }
                }
            }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .frame(height: 180)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            Text("From July to June. Paler years aren't complete.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
