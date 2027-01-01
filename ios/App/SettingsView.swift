import FeynmanCore
import SwiftUI

struct SettingsView: View {
    let model: HomeModel
    @State private var hosts: DeviceHosts
    @State private var airToken = SharedStore.shared.airToken
    @State private var backup = SharedStore.shared.backup
    @State private var prices = PricesDraft(SharedStore.shared.prices)
    @State private var boilerClientID = SharedStore.shared.boilerClientID
    @State private var routerHost = SharedStore.shared.routerHost
    @State private var routerPassword = SharedStore.shared.routerPassword
    @State private var decoHost = SharedStore.shared.decoHost
    @State private var decoPassword = SharedStore.shared.decoPassword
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
                    NavigationLink("Energy prices") { PricesView(draft: $prices) }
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
                    address("Address", text: $hosts.blinds)
                } header: {
                    Text("Warema hub (optional)")
                } footer: {
                    Text("Adds the Blinds tab. Blinds move only when you tap a button.")
                }
                Section {
                    address("Address", text: $routerHost)
                    SecureField("Password", text: $routerPassword)
                } header: {
                    Text("Router (optional)")
                } footer: {
                    Text("For the Network tab. Without an address, the app tries the first one of your home network. The password is the one for the router's own page, not your TP-Link account. It stays in this iPhone's keychain, and the app only reads.")
                }
                Section {
                    address("Address", text: $decoHost)
                    SecureField("Owner's password", text: $decoPassword)
                } header: {
                    Text("Decos (optional)")
                } footer: {
                    Text("For the list of connected devices in the Network tab. Without an address, the app searches for a Deco. It has to be the TP-Link password of the Decos' owner; a manager's doesn't work. It stays in this iPhone's keychain, and the app only reads. While the list is open, the Deco app is signed out.")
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
                    Text("Sends your energy history, the heating's values, your oil readings, the weather station's values and the data use while the app is open. \(backupState)")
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
                        SharedStore.shared.routerHost = routerHost
                        SharedStore.shared.decoHost = decoHost
                        let saved = [model.save(hosts), SharedStore.shared.saveAirToken(airToken), SharedStore.shared.saveRouterPassword(routerPassword), SharedStore.shared.saveDecoPassword(decoPassword), SharedStore.shared.save(BackupTarget(address: backup.address, key: backup.key))]
                        if saved.allSatisfy({ $0 }) { dismiss() } else { passwordFailed = true }
                    }
                }
            }
            .sheet(isPresented: $showsViessmann) { ViessmannLoginView(boiler: model.boiler, clientID: boilerClientID) }
            .sheet(isPresented: $showsPorsche) { PorscheLoginView(car: model.car) }
            .alert("One of the energy prices isn't a number", isPresented: $pricesFailed) {}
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
