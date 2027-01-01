import FeynmanCore
import SwiftUI

/// What the boiler does, and the switch between normal and standby.
struct BoilerView: View {
    let model: BoilerModel
    @State private var asked: BoilerMode?

    private var canSwitch: Bool { BoilerMode.allCases.allSatisfy { model.reading?.state.choices.contains($0) == true } }

    var body: some View {
        let boiler = model.reading?.state
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Boiler", systemImage: "heater.vertical.fill").font(.headline)
                Spacer()
                if model.isLoading || model.sending != nil {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Refresh the boiler", systemImage: "arrow.clockwise") { Task { await model.refresh() } }.labelStyle(.iconOnly)
                }
            }
            .frame(height: 24)
            HStack(alignment: .firstTextBaseline) {
                Text(boiler?.modeText ?? "–").font(.title.bold())
                Spacer()
                if let temperature = boiler?.temperatureC { Text("Boiler water \(Format.temperature(temperature))").font(.subheadline).foregroundStyle(.secondary) }
            }
            .lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
            Picker("Mode", selection: Binding(get: { model.sending ?? boiler?.mode }, set: { if $0 != boiler?.mode { asked = $0 } })) {
                ForEach(BoilerMode.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
            }
            .pickerStyle(.segmented)
            .keepsSwipes()
            .disabled(model.sending != nil || !canSwitch)
            .confirmationDialog(
                asked.map { "Switch the heating to \($0.name.lowercased())?" } ?? "",
                isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), titleVisibility: .visible, presenting: asked
            ) { mode in
                Button("Switch to \(mode.name.lowercased())") { Task { await model.switchTo(mode) } }
            } message: { mode in
                Text(mode == .standby ? "The boiler stops heating the house until you switch it back." : "The boiler heats the house again.")
            }
            if let sending = model.sending {
                Text("Sent. Waiting until the boiler reports \(sending.name.lowercased())…").font(.caption).foregroundStyle(.secondary)
            } else if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            } else if let reading = model.reading, !canSwitch {
                Text("The boiler doesn't offer both modes at the moment. Checked \(reading.at.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
            } else if let reading = model.reading {
                Text("Checked \(reading.at.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

private extension BoilerMode {
    var name: String { self == .normal ? "Normal" : "Standby" }
}

private extension BoilerState {
    var modeText: String? {
        if let mode { return mode.name }
        return switch modeName {
        case "forcedNormal": "Always normal"
        case "forcedReduced": "Always reduced"
        default: modeName
        }
    }
}
