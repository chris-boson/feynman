import FeynmanCore
import SwiftUI

struct BlindsView: View {
    let host: String
    @State private var model = BlindsModel()
    @State private var weather = WeatherModel()
    /// Nil means all blinds together, which is the usual case.
    @State private var selectedId: Int?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                if !model.items.isEmpty {
                    ScrollView {
                        VStack(spacing: 16) {
                            if let error = model.error {
                                Label(error, systemImage: "wifi.exclamationmark")
                                    .font(.footnote).foregroundStyle(.orange)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if model.items.count > 1 { BlindPicker(items: model.items, selectedId: $selectedId) }
                            BlindControls(items: selected, move: move, stop: { Task { await model.stop(selected.map(\.blind)) } })
                                // A setting for one blind must not carry over to another.
                                .id(selectedId)
                                .card()
                            copyLog
                            if weather.isAvailable { WeatherSection(weather: weather) }
                        }
                        .pinsInside()
                        .pageMargins()
                    }
                    .scrollBounceBehavior(.basedOnSize)
                } else if model.isLoading {
                    ProgressView("Connecting…")
                } else {
                    ContentUnavailableView {
                        Label("No blinds", systemImage: "blinds.horizontal.closed")
                    } description: {
                        Text(model.error ?? "")
                    } actions: {
                        copyLog
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .withoutTitleBar()
        }
        .task(id: RunKey(host: host, isActive: scenePhase == .active)) {
            if scenePhase == .active { await model.run(host: host) }
        }
        .task(id: RunKey(host: host, isActive: scenePhase == .active)) {
            if scenePhase == .active { await weather.run(host: host) { model.isBusy } }
        }
    }

    private var copyLog: some View {
        Button("Copy hub log", systemImage: "doc.on.doc") {
            Task { UIPasteboard.general.string = await model.hubLog() }
        }
        .font(.footnote)
    }

    private var selected: [BlindsModel.Item] {
        let match = model.items.filter { $0.id == selectedId }
        return match.isEmpty ? model.items : match
    }

    private func move(to target: @escaping (Blind) -> BlindTarget?) {
        let blinds = selected.map(\.blind)
        Task { await model.move(blinds, to: target) }
    }

    private struct RunKey: Equatable {
        let host: String
        let isActive: Bool
    }
}

/// All blinds at a glance, side by side like the windows. Tapping one limits the controls to it.
private struct BlindPicker: View {
    let items: [BlindsModel.Item]
    @Binding var selectedId: Int?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            tile("All", isSelected: selectedId == nil, label: "All blinds") { selectedId = nil } picture: {
                Image(systemName: "square.grid.2x2.fill").font(.title2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 6))
            }
            ForEach(items) { item in
                tile(item.blind.name, isSelected: selectedId == item.id, label: "\(item.blind.name), \(item.status)") {
                    selectedId = item.id
                } picture: {
                    WindowPicture(height: item.state?.height, angle: item.state?.slatAngle)
                        .opacity(item.isOld ? 0.5 : 1)
                        .overlay {
                            if item.isMoving {
                                ProgressView().padding(6).background(.thinMaterial, in: .circle)
                            } else if item.problem != nil {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            } else if item.state == nil {
                                ProgressView()
                            }
                        }
                }
            }
        }
    }

    private func tile(
        _ name: String, isSelected: Bool, label: String, select: @escaping () -> Void, @ViewBuilder picture: () -> some View
    ) -> some View {
        Button(action: select) {
            VStack(spacing: 6) {
                picture().frame(height: 60)
                Text(name).font(.caption2).fontWeight(isSelected ? .bold : .regular)
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.center).minimumScaleFactor(0.8)
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(isSelected ? Color.accentColor : .clear, lineWidth: 2.5) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct BlindControls: View {
    let items: [BlindsModel.Item]
    let move: (@escaping (Blind) -> BlindTarget?) -> Void
    let stop: () -> Void
    @State private var draft = BlindDraft()
    @State private var lastDrag = Date.distantPast

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            HStack(spacing: 20) {
                HeightControl(height: draft.shownHeight(states), angle: draft.shownAngle(states)) { draft.height = $0 }
                    .frame(width: 150, height: 190)
                    .keepsSwipes()
                VStack(alignment: .leading, spacing: 18) {
                    value("Height", draft.shownHeight(states).map { $0 == 0 ? "Up" : "\($0) %" }, isEdited: draft.height != nil)
                    value("Slats", isRaised ? "–" : draft.shownAngle(states).map { "\($0)°" }, isEdited: draft.slatAngle != nil)
                    SlatPicture(angle: isRaised ? nil : draft.shownAngle(states)).frame(height: 44)
                }
            }
            // A flick that begins on a button must never move a blind.
            if let slats { slatSlider(slats).keepsSwipes() }
            moveButton.keepsSwipes().simultaneousGesture(flick)
            Divider()
            presets.keepsSwipes().simultaneousGesture(flick)
        }
    }

    /// A short flick can end on the button where it began, which would count as a tap.
    private var flick: some Gesture {
        DragGesture(minimumDistance: 15).onChanged { _ in lastDrag = .now }
    }

    private var isTap: Bool { abs(lastDrag.timeIntervalSinceNow) > 0.3 }

    private var states: [BlindState] { items.compactMap(\.state) }
    private var slats: Blind.Slats? { items.compactMap(\.blind.slats).first }
    private var isRaised: Bool { draft.shownHeight(states) == 0 }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(items.count > 1 ? "All \(items.count) blinds" : items.first?.blind.name ?? "").font(.title3.bold())
                Spacer()
                if items.contains(where: \.isMoving) { Text("Moving…").font(.subheadline).foregroundStyle(.secondary) }
            }
            if let checking { Text(checking).font(.footnote).foregroundStyle(.secondary) }
            ForEach(items.filter { $0.problem != nil }) { item in
                Label(items.count > 1 ? "\(item.blind.name): \(item.problem ?? "")" : item.problem ?? "", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private var checking: String? {
        let old = items.filter { $0.isOld && !$0.isMoving && $0.problem == nil }
        guard let first = old.first else { return nil }
        if old.count > 1 { return "Last known positions of \(old.count) blinds. Checking…" }
        return (items.count > 1 ? "\(first.blind.name): position" : "Position") + " from \(first.positionTime). Checking…"
    }

    private func value(_ name: String, _ value: String?, isEdited: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(value ?? (states.isEmpty ? "–" : "Mixed")).font(.title2.bold()).monospacedDigit()
                .foregroundStyle(isEdited ? Color.accentColor : .primary)
        }
        .accessibilityElement(children: .combine)
    }

    private func slatSlider(_ slats: Blind.Slats) -> some View {
        let angle = Binding(
            get: { Double(draft.shownAngle(states) ?? 0) },
            set: { draft.slatAngle = Int($0) }
        )
        return Slider(value: angle, in: Double(slats.minAngle)...Double(slats.maxAngle), step: 5) {
            Text("Slat angle")
        } minimumValueLabel: {
            Text("\(slats.minAngle)°").font(.caption).foregroundStyle(.secondary)
        } maximumValueLabel: {
            Text("\(slats.maxAngle)°").font(.caption).foregroundStyle(.secondary)
        }
        .disabled(isRaised)
        .opacity(draft.shownAngle(states) == nil ? 0.5 : 1)
        .sensoryFeedback(.selection, trigger: draft.slatAngle)
    }

    private var moveButton: some View {
        Button {
            guard isTap else { return }
            let states = states
            let sent = draft
            move { sent.target(for: $0, among: states) }
            draft = BlindDraft()
        } label: {
            Text(moveTitle).fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .disabled(draft.isEmpty)
    }

    private var moveTitle: String {
        if draft.isEmpty { return "Set height or slats" }
        let who = items.count > 1 ? "all \(items.count) blinds" : "blind"
        if draft.height == 0 { return "Raise \(who)" }
        guard let height = draft.height else { return "Turn slats to \(draft.slatAngle ?? 0)°" }
        return "Move \(who) to \(height) %" + (draft.shownAngle(states).map { ", \($0)°" } ?? "")
    }

    private var presets: some View {
        HStack(spacing: 8) {
            ForEach(BlindPreset.allCases, id: \.self) { preset in
                button(preset.name, preset.icon) {
                    guard isTap else { return }
                    draft = BlindDraft()
                    move { $0.target(for: preset) }
                }
            }
            // Always there, because the blind may have been started from a remote.
            button("Stop", "stop.fill", action: stop).tint(items.contains(where: \.isMoving) ? .red : .gray)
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

/// A large blind that is pulled up or down with the finger.
private struct HeightControl: View {
    let height: Int?
    let angle: Int?
    let change: (Int) -> Void

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            WindowPicture(height: height.map(Double.init), angle: angle.map(Double.init))
                .overlay(alignment: .top) {
                    Capsule().fill(Color.accentColor).frame(width: 56, height: 8)
                        .shadow(radius: 1)
                        // Without one common height, the handle waits in the middle.
                        .opacity(height == nil ? 0.4 : 1)
                        .offset(y: min(max(Double(height ?? 50) / 100 * size.height - 4, 2), size.height - 10))
                }
                .contentShape(.rect)
                // The page scrolls too, so the blind has to win the finger.
                .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let percent = drag.location.y / size.height * 100
                    change(min(max(Int((percent / 5).rounded()) * 5, 0), 100))
                })
        }
        .sensoryFeedback(.selection, trigger: height)
        .accessibilityElement()
        .accessibilityLabel("Height")
        .accessibilityValue(height.map { "\($0) percent down" } ?? "Unknown")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 5 : -5
            change(min(max((height ?? 0) + step, 0), 100))
        }
    }
}

/// The blind as seen from inside: how far it is down, and how closed the slats are.
private struct WindowPicture: View {
    let height: Double?
    let angle: Double?

    var body: some View {
        Canvas { context, size in
            let down = (height ?? 0) / 100 * size.height
            let pitch = size.height > 100 ? 12.0 : 6.0
            let closed = min(1, abs(angle ?? 0) / 75)
            for y in stride(from: 0, to: down, by: pitch) {
                let slat = CGRect(x: 0, y: y, width: size.width, height: min(down - y, 1.5 + closed * (pitch - 2.5)))
                context.fill(Path(slat), with: .color(.secondary))
            }
        }
        .background(height == nil ? Color.gray.opacity(0.15) : Color.cyan.opacity(0.25))
        .clipShape(.rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).stroke(.secondary, lineWidth: 1.5) }
        .accessibilityHidden(true)
    }
}

/// The slats from the side, so that the angle can be seen.
private struct SlatPicture: View {
    let angle: Int?

    var body: some View {
        HStack(spacing: 14) {
            ForEach(0..<4, id: \.self) { _ in
                Capsule().fill(angle == nil ? Color.gray.opacity(0.3) : .primary)
                    .frame(width: 26, height: 4)
                    .rotationEffect(.degrees(Double(angle ?? 0)))
                    .frame(width: 14)
            }
        }
        .animation(.snappy, value: angle)
        .accessibilityHidden(true)
    }
}

private extension BlindsModel.Item {
    var status: String {
        if isMoving { return "Moving…" }
        if let state { return state.summary(for: blind) + (isOld ? ", as of \(positionTime)" : "") }
        return error == nil ? "Reading…" : "Position unknown"
    }

    var problem: String? {
        if let error { return error }
        if state?.isBlocked == true { return "Blocked by the hub, for example because of wind." }
        if state?.isOutOfReach == true { return "The hub can't reach this blind." }
        return nil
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
