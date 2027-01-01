import FeynmanCore
import SwiftUI

/// The car's battery, whether it charges, and its charging target.
struct CarView: View {
    let model: CarModel
    /// What the owner has picked but not sent.
    @State private var picked: Int?
    /// What waits for the owner's yes.
    @State private var asked: CarCommand?

    var body: some View {
        VStack(spacing: 16) {
            battery
            if let car = model.reading?.state {
                CarClimate(car: car, sending: model.sending) { asked = $0 }
                CarActions(car: car, sending: model.sending) { asked = $0 }
                CarDetails(car: car)
            }
        }
        .confirmationDialog(
            asked?.question ?? "", isPresented: Binding { asked != nil } set: { if !$0 { asked = nil } }, titleVisibility: .visible, presenting: asked
        ) { command in
            Button(command.confirmation) {
                if case .target = command { picked = nil }
                Task { await model.send(command) }
            }
        } message: { command in
            Text(command.warning)
        }
    }

    private var battery: some View {
        let car = model.reading?.state
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Taycan", systemImage: "car.fill").font(.headline)
                Spacer()
                if model.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Refresh the car", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                        .labelStyle(.iconOnly).disabled(model.sending != nil)
                }
            }
            .frame(height: 24)
            HStack(alignment: .firstTextBaseline) {
                Text(Format.percent(car?.batteryPercent)).font(.title.bold())
                Text(car?.rangeKm.map { "\(Int($0.rounded())) km" } ?? "").foregroundStyle(.secondary)
                Spacer()
                Text(car?.summary ?? "").font(.subheadline).multilineTextAlignment(.trailing)
            }
            .monospacedDigit()
            .accessibilityElement(children: .combine)
            BatteryBar(level: car?.batteryPercent, target: car?.targetPercent)
            if let car, let target = car.targetPercent {
                if car.canChangeTarget { targetControl(target) } else { Text("Charges to \(target) %").font(.subheadline) }
            }
            if let error = model.error { Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange) }
            if let reported = car?.reportedAt {
                Text("Reported by the car \(reported.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    @ViewBuilder
    private func targetControl(_ target: Int) -> some View {
        let shown = picked ?? model.sending?.target ?? target
        Stepper(value: Binding(get: { shown }, set: { picked = $0 == target ? nil : $0 }), in: PorscheClient.targets, step: 5) {
            Text("Charge to \(shown) %").monospacedDigit()
        }
        .disabled(model.sending != nil)
        // It keeps its place, so that the page below doesn't jump.
        Button {
            asked = .target(shown)
        } label: {
            Text(model.sending?.target != nil ? "Sending to the car…" : picked == nil ? "Target in the car: \(target) %" : "Change from \(target) % to \(shown) %")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered).disabled(picked == nil || model.sending != nil)
    }
}

private extension CarState {
    var summary: String {
        switch plug {
        case .charging: chargingKW.map { $0 > 0 ? String(format: "Charging at %.1f kW", $0) : "Charging" } ?? "Charging"
        case .waiting: hasSchedule ? "Plugged in,\nwaiting for the schedule" : "Plugged in, paused"
        case .full: "Plugged in, target reached"
        case .connected: "Plugged in, not charging"
        case .unplugged: "Not plugged in"
        case .failed: "Charging failed"
        case .unknown: "Not charging"
        }
    }
}

private struct BatteryBar: View {
    let level: Double?
    let target: Int?

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(Color.level).frame(width: space.size.width * min(1, max(0, (level ?? 0) / 100)))
                if let target {
                    Rectangle().fill(.primary).frame(width: 2, height: 16).offset(x: space.size.width * Double(target) / 100 - 1)
                }
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}
