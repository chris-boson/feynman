import FeynmanCore
import SwiftUI

struct SettingsView: View {
    let model: HomeModel
    @State private var hosts: DeviceHosts
    @State private var passwordFailed = false
    @Environment(\.dismiss) private var dismiss

    init(model: HomeModel) {
        self.model = model
        _hosts = State(initialValue: model.hosts)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    address("Address, such as 192.168.1.20", text: $hosts.inverter)
                    SecureField("Password, if you set one", text: $hosts.password)
                } header: {
                    Text("Kostal inverter")
                } footer: {
                    Text("The app only reads from the inverter and heating rod. The password stays in this iPhone's keychain.")
                }
                Section {
                    address("Address", text: $hosts.heatingRod)
                } header: {
                    Text("Heating rod (optional)")
                } footer: {
                    Text("If the router gives it a new address, the app finds it by itself.")
                }
                Section {
                    address("Address", text: $hosts.blinds)
                } header: {
                    Text("Warema hub (optional)")
                } footer: {
                    Text("Adds the Blinds tab. Blinds move only when you tap a button.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if model.save(hosts) { dismiss() } else { passwordFailed = true }
                    }
                }
            }
            .alert("The password couldn't be saved", isPresented: $passwordFailed) {}
        }
    }

    private func address(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}
