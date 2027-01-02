import Charts
import FeynmanCore
import SwiftUI

struct HeatingView: View {
    let boiler: BoilerModel
    let oil: OilModel
    let rod: RodModel
    let energy: HistoryModel
    @State private var edited: OilEntry?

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
                    ScrollView { content.pageMargins() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Heating")
            .withoutTitleBar()
            .sheet(item: $edited) { OilEntryView(oil: oil, entry: $0) }
        }
    }

    private func add(_ kind: OilEntry.Kind) { edited = OilEntry(day: LocalDay(.now), kind: kind, litres: 0) }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if boiler.isSignedIn { BoilerView(model: boiler) }
            if let error = oil.error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange) }
            OilSummary(history: oil.history, add: add)
            HeatingTimelineView(oil: oil, rod: rod, energy: energy)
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
                figure("In the tank", about + Format.litres(history.level))
                Divider()
                figure("Since July", about + Format.litres(history.thisYear?.now.litres))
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
            if let estimate = history.estimate {
                Text("Includes about \(Format.litres(estimate.litres)) since then, probably \(Format.litres(estimate.range.lowerBound)) to \(Format.litres(estimate.range.upperBound)). It is estimated from the water temperature, the weather and the house's electricity. Your next reading corrects it."
                    + (estimate.knownShare < 0.9 ? " Nothing is known about \(Int(((1 - estimate.knownShare) * 100).rounded())) % of that time, so it may be more." : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if history.level == nil {
                Text("Enter the level in the tank once with the Add button, and the app keeps track of it.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var about: String { history.estimate == nil ? "" : "~ " }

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
    /// Its place in the list. Names as the scale would label every single bar.
    @State private var selected: Double?

    /// Only some of many fit, and at the edges they would be cut off.
    private var labelled: [Int] {
        guard years.count > 6 else { return Array(years.indices) }
        return years.indices.filter { $0 > 0 && ($0 - years.count + 2) % 4 == 0 }
    }

    private var shown: HeatingYear? {
        guard let selected, !years.isEmpty else { return years.last }
        return years[min(max(Int(selected.rounded()), 0), years.count - 1)]
    }

    private var title: some View { Text("Heating years").font(.headline) }

    private func value(_ year: HeatingYear) -> some View {
        Text("\(year.name): \(Format.litres(year.litres))\(year.isComplete ? "" : ", not complete")").font(.subheadline).monospacedDigit()
    }

    var body: some View {
        let shown = shown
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
            Chart(Array(years.enumerated()), id: \.element.id) { index, year in
                RectangleMark(
                    xStart: .value("Year", Double(index) - 0.36), xEnd: .value("Year", Double(index) + 0.36),
                    yStart: .value("Litres", 0), yEnd: .value("Litres", year.litres)
                )
                .foregroundStyle(Color.oil.opacity(year.isComplete ? 1 : 0.45))
                .cornerRadius(2)
                .accessibilityLabel(year.name)
                .accessibilityValue(Format.litres(year.litres))
            }
            .chartXScale(domain: -0.5...(Double(max(years.count, 1)) - 0.5))
            .chartXSelection(value: $selected)
            // By itself, the selection only follows a long press inside a scroll view.
            .chartGesture { chart in
                SpatialTapGesture().onEnded { tap in
                    if selected == nil { chart.selectXValue(at: tap.location.x) } else { selected = nil }
                }
            }
            .chartXAxis {
                AxisMarks(values: labelled) { value in
                    AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
                        Text(value.as(Int.self).map { years[$0].name } ?? "").font(.caption2).lineLimit(1).fixedSize()
                    }
                }
            }
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .frame(height: 180)
            .widerInCard()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            Text("From July to June. Paler years aren't complete.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
