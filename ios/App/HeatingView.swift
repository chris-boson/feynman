import Charts
import FeynmanCore
import SwiftUI

struct HeatingView: View {
    let oil: OilModel
    @State private var edited: OilEntry?

    var body: some View {
        NavigationStack {
            Group {
                if oil.log.entries.isEmpty, oil.error == nil {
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
    }

    private func add(_ kind: OilEntry.Kind) { edited = OilEntry(day: LocalDay(.now), kind: kind, litres: 0) }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let error = oil.error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange) }
            OilSummary(history: oil.history, add: add)
            OilTimelineView(oil: oil)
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

private struct OilTimelineView: View {
    let oil: OilModel
    @State private var content: OilTimeline
    @State private var model: TimelineModel

    init(oil: OilModel) {
        self.oil = oil
        let content = OilTimeline(oil)
        _content = State(initialValue: content)
        _model = State(initialValue: TimelineModel(content, span: .year))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Oil used").font(.title2.bold())
            TimelineNavigation(model: model).card()
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(selected ?? "Drag, pinch, or tap for values").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(Format.litres(oil.history.used(from: model.shown.start, to: model.shown.end))).font(.title3.bold())
                }
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                TimelineChart(model: model) { viewport, range in
                    OilDrawing(
                        bars: oil.history.bars(OilTimeline.detail(viewport), in: viewport),
                        step: ChartScale.fitting(range.upperBound * 0.999).step, selection: model.selection
                    )
                }
                .accessibilityElement()
                .accessibilityLabel("Oil timeline, \(model.shown.title)")
                .accessibilityAdjustableAction { model.step($0 == .increment ? 1 : -1) }
                Text("Spread evenly between two readings, so single days are only an average.").font(.caption).foregroundStyle(.secondary)
            }
            .card()
            .sensoryFeedback(.selection, trigger: model.selection)
        }
        .onAppear { model.refresh() }
        .background { TimelineRefresher(model: model, revision: { oil.revision }) }
    }

    private var selected: String? {
        guard let time = model.selection, time >= model.shown.start, time <= model.shown.end, let bar = content.bar(at: time, in: model.shown) else { return nil }
        return "\(OilTimeline.detail(model.shown).title(bar.day)): \(bar.litres < 9.95 ? String(format: "%.1f l", bar.litres) : Format.litres(bar.litres))"
    }
}

private struct OilDrawing: TimelineDrawing {
    let bars: [OilBar]
    let step: Double
    let selection: Double?

    var unit: String { "litres" }
    var trailingLabels: [String] { [] }

    func draw(_ context: GraphicsContext, _ plot: TimelinePlot) {
        for bar in bars {
            let left = plot.x(bar.start), width = plot.x(bar.end) - left, top = plot.y(bar.litres)
            let isFaded = selection.map { !(bar.start..<bar.end).contains($0) } ?? false
            let rect = CGRect(x: left + width * 0.15, y: top, width: width * 0.7, height: plot.area.maxY - top)
            context.fill(Path(rect), with: .color(.oil.opacity(isFaded ? 0.35 : 1)))
        }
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

    var body: some View {
        let shown = years.first { $0.name == selected } ?? years.last
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Heating years").font(.headline)
                Spacer()
                if let shown { Text("\(shown.name): \(Format.litres(shown.litres))\(shown.isComplete ? "" : ", not complete")").font(.subheadline).monospacedDigit() }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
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
