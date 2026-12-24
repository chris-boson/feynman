import FeynmanCore
import SwiftUI

struct BlindsView: View {
    let host: String
    @State private var model = BlindsModel()
    @State private var request: MoveRequest?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                if !model.items.isEmpty {
                    ScrollView {
                        VStack(spacing: 16) {
                            if model.items.count > 1 { allBlinds.card() }
                            ForEach(model.items) { item in
                                BlindCard(item: item, move: { request = $0 }, stop: { stop([item.blind]) }).card()
                            }
                        }
                        .padding()
                    }
                } else if model.isLoading {
                    ProgressView("Connecting…")
                } else {
                    ContentUnavailableView("No blinds", systemImage: "blinds.horizontal.closed", description: Text(model.error ?? ""))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Blinds")
            .navigationBarTitleDisplayMode(.inline)
            // House rule: nothing in the house moves without a confirmation (docs/home-energy-plan.md).
            .alert(request?.question ?? "", isPresented: isAsking, presenting: request) { request in
                Button("Move") { Task { await model.move(request.blinds, to: request.target) } }
                Button("Cancel", role: .cancel) {}
            }
        }
        .task(id: RunKey(host: host, isActive: scenePhase == .active)) {
            if scenePhase == .active { await model.run(host: host) }
        }
    }

    private var isAsking: Binding<Bool> { Binding(get: { request != nil }, set: { if !$0 { request = nil } }) }

    private var allBlinds: some View {
        let blinds = model.items.map(\.blind)
        return VStack(alignment: .leading, spacing: 12) {
            Text("All blinds").font(.headline)
            PresetButtons(isMoving: model.items.contains(where: \.isMoving)) { preset in
                request = MoveRequest(question: "All blinds: \(preset.name.lowercased())?", blinds: blinds) { $0.target(for: preset) }
            } stop: {
                stop(blinds)
            }
        }
    }

    // Stopping needs no confirmation: it has to be quick.
    private func stop(_ blinds: [Blind]) { Task { await model.stop(blinds) } }

    private struct RunKey: Equatable {
        let host: String
        let isActive: Bool
    }
}

struct MoveRequest {
    let question: String
    let blinds: [Blind]
    let target: (Blind) -> BlindTarget
}

private struct BlindCard: View {
    let item: BlindsModel.Item
    let move: (MoveRequest) -> Void
    let stop: () -> Void
    @State private var isAdjusting = false
    @State private var height = 0.0
    @State private var angle = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                WindowPicture(state: item.state, maxAngle: Double(item.blind.slats?.maxAngle ?? 90)).frame(width: 54, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.blind.name).font(.headline)
                    Text(status).font(.subheadline).foregroundStyle(.secondary)
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
                if item.isMoving { ProgressView() }
            }
            .accessibilityElement(children: .combine)

            PresetButtons(isMoving: item.isMoving) { preset in
                move(MoveRequest(question: "\(item.blind.name): \(preset.name.lowercased())?", blinds: [item.blind]) { $0.target(for: preset) })
            } stop: {
                stop()
            }

            DisclosureGroup("Adjust", isExpanded: $isAdjusting) { sliders.padding(.top, 8) }
                .font(.subheadline)
        }
        .onChange(of: isAdjusting) { _, isOpen in
            guard isOpen else { return }
            height = item.state?.height ?? 0
            angle = item.state?.slatAngle ?? 0
        }
    }

    private var sliders: some View {
        VStack(spacing: 10) {
            LabeledContent("Height", value: "\(Int(height)) % down")
            Slider(value: $height, in: 0...100, step: 5) { Text("Height") }
            if let slats = item.blind.slats {
                LabeledContent("Slats", value: "\(Int(angle))°")
                Slider(value: $angle, in: Double(slats.minAngle)...Double(slats.maxAngle), step: 5) { Text("Slats") }
            }
            Button("Move here") {
                let target = BlindTarget(height: Int(height), slatAngle: item.blind.slats == nil ? nil : Int(angle))
                move(MoveRequest(question: "\(item.blind.name): \(Int(height)) % down?", blinds: [item.blind]) { _ in target })
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var status: String {
        if item.isMoving { return "Moving…" }
        return item.state?.summary(for: item.blind) ?? (item.error == nil ? "Reading…" : "Position unknown")
    }

    private var problem: String? {
        if let error = item.error { return error }
        if item.state?.isBlocked == true { return "Blocked by the hub, for example because of wind." }
        if item.state?.isOutOfReach == true { return "The hub can't reach this blind." }
        return nil
    }
}

private struct PresetButtons: View {
    let isMoving: Bool
    let choose: (BlindPreset) -> Void
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(BlindPreset.allCases, id: \.self) { preset in
                button(preset.name, preset.icon) { choose(preset) }.tint(.accentColor)
            }
            // Always there, because the blind may have been started from a remote.
            button("Stop", "stop.fill", action: stop).tint(isMoving ? .red : .gray)
        }
        .buttonStyle(.bordered)
    }

    private func button(_ name: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).frame(height: 20)
                Text(name).font(.caption)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
    }
}

/// The blind as seen from inside: how far it is down, and how closed the slats are.
private struct WindowPicture: View {
    let state: BlindState?
    let maxAngle: Double

    var body: some View {
        Canvas { context, size in
            let count = 10
            let pitch = size.height / Double(count)
            let down = Int(((state?.height ?? 0) / 100 * Double(count)).rounded())
            let closed = min(1, abs(state?.slatAngle ?? 0) / max(1, maxAngle))
            for index in 0..<down {
                let slat = CGRect(x: 0, y: Double(index) * pitch, width: size.width, height: 1.5 + closed * (pitch - 2))
                context.fill(Path(slat), with: .color(.secondary))
            }
        }
        .background(state?.height == nil ? Color.gray.opacity(0.15) : Color.cyan.opacity(0.25))
        .clipShape(.rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).stroke(.secondary, lineWidth: 1.5) }
        .accessibilityHidden(true)
    }
}

private extension BlindPreset {
    var name: String {
        switch self {
        case .up: "Up"
        case .shade: "Shade"
        case .closed: "Closed"
        }
    }

    var icon: String {
        switch self {
        case .up: "arrow.up"
        case .shade: "blinds.horizontal.open"
        case .closed: "blinds.horizontal.closed"
        }
    }
}
