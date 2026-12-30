import FeynmanCore
import SwiftUI

struct SettingsView: View {
    let model: HomeModel
    @State private var hosts: DeviceHosts
    @State private var airToken = SharedStore.shared.airToken
    @State private var backup = SharedStore.shared.backup
    @State private var prices = PricesDraft(SharedStore.shared.prices)
    @State private var rodToken = SharedStore.shared.rodToken
    @State private var rodSerial = SharedStore.shared.rodSerial
    @State private var boilerClientID = SharedStore.shared.boilerClientID
    @State private var showsViessmann = false
    @State private var showsPorsche = false
    @State private var pricesFailed = false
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
                    NavigationLink("Electricity prices") { PricesView(draft: $prices) }
                } footer: {
                    Text("For the cost and savings in the Energy tab. They stay on this iPhone.")
                }
                Section {
                    address("Address", text: $hosts.heatingRod)
                } header: {
                    Text("Heating rod (optional)")
                } footer: {
                    Text("If the router gives it a new address, the app finds it by itself.")
                }
                Section {
                    SecureField("Token", text: $rodToken)
                    TextField("Serial number, found by itself at home", text: $rodSerial).keyboardType(.numberPad)
                } header: {
                    Text("my-PV cloud (optional)")
                } footer: {
                    Text("Loads the heating rod's past values for the Heating tab. Create the token at live.my-pv.com in the rod's settings; it works after about 10 minutes. The token could also control the rod, but the app only reads. It stays in this iPhone's keychain.")
                }
                Section {
                    address("Address", text: $hosts.blinds)
                } header: {
                    Text("Warema hub (optional)")
                } footer: {
                    Text("Adds the Blinds tab. Blinds move only when you tap a button.")
                }
                Section {
                    SecureField("Access token", text: $airToken)
                } header: {
                    Text("Awair cloud (optional)")
                } footer: {
                    Text("Loads the past values for the Air tab. The token stays in this iPhone's keychain and is only sent to Awair.")
                }
                Section {
                    if model.car.isSignedIn {
                        Button("Sign out of Porsche", role: .destructive) { model.car.signOut() }
                    } else {
                        Button("Sign in to Porsche") { showsPorsche = true }
                    }
                } header: {
                    Text("Porsche (optional)")
                } footer: {
                    Text("Shows the car's battery and lets you change its charging target. This is not an official connection, so it can stop working.")
                }
                Section {
                    if model.boiler.isSignedIn {
                        Button("Sign out of Viessmann", role: .destructive) { model.boiler.signOut() }
                    } else {
                        TextField("Client ID", text: $boilerClientID).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Sign in to Viessmann") { showsViessmann = true }
                            .disabled(boilerClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: {
                    Text("Viessmann (optional)")
                } footer: {
                    Text("Shows the boiler in the Heating tab and lets you switch it between normal and standby. The client ID comes from Viessmann's developer portal. The access stays in this iPhone's keychain and has to be renewed about every 180 days.")
                }
                Section {
                    address("Address of your Google script", text: $backup.address)
                    SecureField("Key", text: $backup.key)
                } header: {
                    Text("Backup to Google Drive (optional)")
                } footer: {
                    Text("Sends your energy history, oil readings and the burner's hours while the app is open. \(backupState)")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let prices = prices.prices else { return pricesFailed = true }
                        model.save(prices)
                        SharedStore.shared.rodSerial = rodSerial
                        let saved = [model.save(hosts), SharedStore.shared.saveAirToken(airToken), SharedStore.shared.saveRodToken(rodToken), SharedStore.shared.save(BackupTarget(address: backup.address, key: backup.key))]
                        model.rodHistory.settingsChanged()
                        if saved.allSatisfy({ $0 }) { dismiss() } else { passwordFailed = true }
                    }
                }
            }
            .sheet(isPresented: $showsViessmann) { ViessmannLoginView(boiler: model.boiler, clientID: boilerClientID) }
            .sheet(isPresented: $showsPorsche) { PorscheLoginView(car: model.car) }
            .alert("One of the electricity prices isn't a number", isPresented: $pricesFailed) {}
            .alert("The password, token or key couldn't be saved", isPresented: $passwordFailed) {}
        }
    }

    private var backupState: String {
        if let error = model.backup.error { return error }
        guard let last = model.backup.last else { return "Nothing has been sent yet." }
        return "Last backup: \(last.formatted(date: .abbreviated, time: .shortened))."
    }

    private func address(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}
