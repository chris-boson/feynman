import FeynmanCore
import SwiftUI

/// The car's battery, whether it charges, and its charging target.
struct CarView: View {
    let model: CarModel
    /// What the owner has picked but not sent.
    @State private var picked: Int?
    @State private var confirms = false

    var body: some View {
        let car = model.reading?.state
        VStack(alignment: .leading, spacing: 14) {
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
        let shown = picked ?? model.sending ?? target
        Stepper(value: Binding(get: { shown }, set: { picked = $0 == target ? nil : $0 }), in: PorscheClient.targets, step: 5) {
            Text("Charge to \(shown) %").monospacedDigit()
        }
        .disabled(model.sending != nil)
        // It keeps its place, so that the page below doesn't jump.
        Button {
            confirms = true
        } label: {
            Text(model.sending != nil ? "Sending to the car…" : picked == nil ? "Target in the car: \(target) %" : "Change from \(target) % to \(shown) %")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered).disabled(picked == nil || model.sending != nil)
        .confirmationDialog("Change the charging target to \(shown) %?", isPresented: $confirms, titleVisibility: .visible) {
            Button("Change to \(shown) %") {
                picked = nil
                Task { await model.setTarget(shown) }
            }
        } message: {
            Text("This wakes the car. If it is plugged in, it may start or stop charging.")
        }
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
