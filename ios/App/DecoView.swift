import Charts
import FeynmanCore
import SwiftUI

/// What goes through the Decos right now, in total and by device. Live while the page is open.
struct DecoSection: View {
    let model: DecoModel
    let start: () -> Void
    let stop: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Right now").font(.headline)
                Spacer()
                if model.hasPassword, model.phase == .live { Button("Sign out", action: stop).font(.subheadline) }
            }
            if !model.hasPassword {
                Text("With the password of your Decos' owner, the app shows who is connected and how much data they use right now. It only reads, but it signs you out of the Deco app.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Enter it in the settings", action: openSettings)
            } else {
                if let report = model.report { total(report).opacity(isOld ? 0.5 : 1) }
                state
                if let report = model.report { devices(report).opacity(isOld ? 0.5 : 1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// From an earlier visit, or from before this one ended.
    private var isOld: Bool { model.readAt != nil && model.phase != .live }

    @ViewBuilder private func total(_ report: DecoReport) -> some View {
        // The first answers don't name everyone yet.
        if model.readAt != nil {
            VStack(alignment: .leading, spacing: 4) {
                Speeds(down: report.down, up: report.up).font(.title3.weight(.semibold))
                Text([report.clients.count == 1 ? "1 device" : "\(report.clients.count) devices", report.busiest.map { "most of it \($0.name)" }]
                    .compactMap { $0 }.joined(separator: ", "))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if !model.trace.isEmpty { SpeedChart(trace: model.trace) }
        }
    }

    @ViewBuilder private var state: some View {
        if let error = model.error {
            Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
        }
        switch model.phase {
        case .waiting: progress("Waiting for your home network…")
        case .idle, .searching: progress("Looking for a Deco…")
        case .signingIn: progress("Signing in…")
        case .reading: progress("Asking the Decos for their devices…")
        case .live:
            if let read = model.firstReadTook {
                note(model.signInTook.map { "Signing in took \(seconds($0)), the first list \(seconds(read))." } ?? "Still signed in, the first list took \(seconds(read)).")
            }
        case .ended: EmptyView()
        }
        if isOld, let readAt = model.readAt { note("Last read \(readAt.formatted(date: .omitted, time: .standard))") }
        if model.phase == .ended {
            if model.isRefused {
                Button("Change it in the settings", action: openSettings)
            } else {
                Button("Sign in again", action: start)
            }
        }
    }

    @ViewBuilder private func devices(_ report: DecoReport) -> some View {
        ForEach(report.points) { point in
            group(report.clients(at: point.id), [point.name, point.isMain && point.isOnline ? "main Deco" : nil, point.isOnline ? nil : "offline"], isOffline: !point.isOnline)
        }
        group(report.clients(at: nil), ["All Decos"], isOffline: false)
    }

    @ViewBuilder private func group(_ clients: [DecoReport.Client], _ title: [String?], isOffline: Bool) -> some View {
        if !clients.isEmpty || isOffline {
            Text(title.compactMap { $0 }.joined(separator: ", "))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 8)
            // By name, so that they don't swap places all the time.
            let sorted = clients.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
            ForEach(sorted) { client in
                if client.id != sorted.first?.id { Divider() }
                ClientRow(client: client)
            }
        }
    }

    private func note(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(.secondary) }

    private func seconds(_ time: TimeInterval) -> String { "\(time.formatted(.number.precision(.fractionLength(1)))) s" }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

/// The last minutes. The colors are those of the arrows above it.
private struct SpeedChart: View {
    let trace: [DecoModel.Speed]

    var body: some View {
        let end = trace.last?.at ?? .now
        VStack(alignment: .leading, spacing: 4) {
            Chart {
                ForEach(trace) { line($0, $0.down, "Down", .green) }
                ForEach(trace) { line($0, $0.up, "Up", .orange) }
                // One reading draws no line yet.
                if let last = trace.last {
                    PointMark(x: .value("Time", last.at), y: .value("Speed", last.down)).foregroundStyle(.green).symbolSize(24)
                    PointMark(x: .value("Time", last.at), y: .value("Speed", last.up)).foregroundStyle(.orange).symbolSize(24)
                }
            }
            .chartXScale(domain: end.addingTimeInterval(-DecoModel.traceLength)...end)
            .chartYScale(domain: 0...max(100, trace.map { max($0.down, $0.up) }.max() ?? 0))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel { if let speed = value.as(Double.self) { Text(Speeds.text(speed)) } }
                }
            }
            .frame(height: 110)
            .accessibilityLabel("Speed in the last five minutes")
            Text("Last 5 minutes").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func line(_ speed: DecoModel.Speed, _ value: Double, _ direction: String, _ color: Color) -> some ChartContent {
        LineMark(x: .value("Time", speed.at), y: .value("Speed", value), series: .value("Direction", "\(direction) \(speed.visit)")).foregroundStyle(color)
    }
}

private struct ClientRow: View {
    let client: DecoReport.Client

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(client.name).lineLimit(1)
                if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            Speeds(down: client.down, up: client.up).font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }

    private var note: String {
        [client.connection?.name, client.isGuest ? "guest network" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

private struct Speeds: View {
    let down: Double
    let up: Double

    var body: some View {
        HStack(spacing: 10) {
            speed(down, "arrow.down", "down", .green)
            speed(up, "arrow.up", "up", .orange)
        }
        .monospacedDigit()
        // A long name gives way, not the numbers.
        .lineLimit(1).fixedSize()
        // An idle device should step back behind the busy ones.
        .foregroundStyle(down + up > 0 ? .primary : .tertiary)
    }

    private func speed(_ value: Double, _ symbol: String, _ direction: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).imageScale(.small).bold().foregroundStyle(value > 0 ? AnyShapeStyle(color) : AnyShapeStyle(.tertiary))
            Text(Self.text(value))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Self.text(value)) \(direction)")
    }

    static func text(_ kilobits: Double) -> String {
        kilobits < 1000
            ? "\(Int(kilobits.rounded())) kbps"
            : "\((kilobits / 1000).formatted(.number.precision(.fractionLength(kilobits < 100_000 ? 1 : 0)))) Mbps"
    }
}

private extension DecoReport.Connection {
    var name: String {
        switch self {
        case .wired: "Cable"
        case .band2: "2.4 GHz"
        case .band5: "5 GHz"
        case .band6: "6 GHz"
        }
    }
}
