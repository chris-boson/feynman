import FeynmanCore
import SwiftUI

/// The way to the list, which doesn't sign in by itself.
struct DecoSection: View {
    let model: DecoModel
    let open: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connected devices").font(.headline)
            if model.hasPassword {
                Text("Shows who is connected to your Decos and how much data they use right now. That signs you out of the Deco app.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Show devices", action: open)
            } else {
                Text("With the password of your Decos' owner, the app shows who is connected and how much data they use right now. It only reads.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Enter it in the settings", action: openSettings)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// Who is connected to which Deco, live while it is open.
struct DecoClientsView: View {
    let home: HomeModel
    @State private var visit = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    private var model: DecoModel { home.decos }

    var body: some View {
        NavigationStack {
            List {
                Section { state }
                if let report = model.report {
                    ForEach(report.points) { point in
                        clients(report.clients(at: point.id), title: point.name, note: note(point))
                    }
                    .opacity(isOld ? 0.5 : 1)
                    clients(report.clients(at: nil), title: "All Decos", note: nil)
                        .opacity(isOld ? 0.5 : 1)
                }
            }
            .navigationTitle("Connected devices")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if model.phase == .live {
                        Button("Sign out") {
                            dismiss()
                            model.signOut()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        // A new visit after a break, because the Deco doesn't wait for the app.
        .task(id: Visit(number: visit, isActive: scenePhase != .background)) {
            if scenePhase != .background { await model.run(home) }
        }
    }

    private struct Visit: Equatable {
        let number: Int
        let isActive: Bool
    }

    /// From the last visit, or from before this one ended.
    private var isOld: Bool { model.readAt != nil && model.phase != .live }

    @ViewBuilder private var state: some View {
        if let report = model.report, model.readAt != nil {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(report.clients.count) devices").font(.headline)
                Speeds(down: report.down, up: report.up)
                if let busiest = report.busiest {
                    Text("Most of it: \(busiest.name)").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
        if let error = model.error {
            Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange)
        }
        switch model.phase {
        case .idle, .searching: progress("Looking for a Deco…")
        case .signingIn: progress("Signing in…")
        case .reading: progress("Asking the Decos for their devices…")
        case .live:
            if let read = model.firstReadTook {
                Text(model.signInTook.map { "Signing in took \(seconds($0)), the first list \(seconds(read))." } ?? "Still signed in, the first list took \(seconds(read)).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        case .ended: EmptyView()
        }
        if isOld, let readAt = model.readAt {
            Text("Last read \(readAt.formatted(date: .omitted, time: .standard))").font(.footnote).foregroundStyle(.secondary)
        }
        if model.phase == .ended {
            Button("Sign in again") { visit += 1 }
        }
    }

    private func seconds(_ time: TimeInterval) -> String { "\(time.formatted(.number.precision(.fractionLength(1)))) s" }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func note(_ point: DecoReport.Point) -> String? {
        point.isOnline ? point.isMain ? "main Deco" : nil : "offline"
    }

    @ViewBuilder private func clients(_ clients: [DecoReport.Client], title: String, note: String?) -> some View {
        if !clients.isEmpty || note == "offline" {
            Section {
                // By name, so that they don't swap places all the time.
                ForEach(clients.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }) { ClientRow(client: $0) }
            } header: {
                Text([title, note].compactMap { $0 }.joined(separator: ", "))
            }
        }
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
            Speeds(down: client.down, up: client.up)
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
        .font(.subheadline).monospacedDigit()
        // A long name gives way, not the numbers.
        .lineLimit(1).fixedSize()
        // An idle device should step back behind the busy ones.
        .foregroundStyle(down + up > 0 ? .primary : .tertiary)
    }

    private func speed(_ value: Double, _ symbol: String, _ direction: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.caption2.bold()).foregroundStyle(value > 0 ? AnyShapeStyle(color) : AnyShapeStyle(.tertiary))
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
