import FeynmanCore
import SwiftUI

/// Prices while they are being typed.
struct PricesDraft {
    struct Entry: Identifiable {
        let id = UUID()
        /// Nil for the price before all others.
        var from: Date?
        var perKWh = ""
        var hasNight = false
        var night = ""
        var fromHour = 0
        var untilHour = 6
        var perMonth = ""
        var isEstimate = false
    }

    var entries: [Entry]
    var feedIn: String
    var oil: String

    init(_ prices: EnergyPrices) {
        func text(_ value: Double?) -> String { value.map { "\($0)" } ?? "" }
        entries = prices.ordered.map { tariff in
            Entry(
                from: tariff.from?.date, perKWh: text(tariff.perKWh), hasNight: tariff.night != nil, night: text(tariff.night?.perKWh),
                fromHour: tariff.night?.fromHour ?? 0, untilHour: tariff.night?.untilHour ?? 6,
                perMonth: text(tariff.perMonth), isEstimate: tariff.isEstimate
            )
        }
        feedIn = text(prices.feedInPerKWh)
        oil = text(prices.oilPerLitre)
    }

    /// Nil if something isn't a number.
    var prices: EnergyPrices? {
        var tariffs: [Tariff] = []
        for entry in entries {
            guard let perKWh = EnergyPrices.number(entry.perKWh), isValid(entry.perMonth) else { return nil }
            var tariff = Tariff(from: entry.from.map { LocalDay($0) }, perKWh: perKWh, perMonth: EnergyPrices.number(entry.perMonth), isEstimate: entry.isEstimate)
            if entry.hasNight {
                guard let night = EnergyPrices.number(entry.night) else { return nil }
                tariff.night = Tariff.Night(perKWh: night, fromHour: entry.fromHour, untilHour: entry.untilHour)
            }
            tariffs.append(tariff)
        }
        guard isValid(feedIn), isValid(oil) else { return nil }
        return EnergyPrices(tariffs: tariffs, feedInPerKWh: EnergyPrices.number(feedIn), oilPerLitre: EnergyPrices.number(oil))
    }

    /// An empty field is fine, but one with something else than a number isn't.
    private func isValid(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).isEmpty || EnergyPrices.number(text) != nil
    }
}

struct PricesView: View {
    @Binding var draft: PricesDraft

    var body: some View {
        Form {
            ForEach(draft.entries) { shown in
                let item = binding(shown)
                let entry = item.wrappedValue
                Section {
                    if let from = entry.from {
                        DatePicker("From", selection: Binding(get: { from }, set: { item.wrappedValue.from = $0 }), displayedComponents: .date)
                    }
                    number("Per kWh", item.perKWh)
                    Toggle("Cheaper at night", isOn: item.hasNight)
                    if entry.hasNight {
                        number("Per kWh at night", item.night)
                        hour("Night from", item.fromHour)
                        hour("Night until", item.untilHour)
                    }
                    number("Standing charge per month", item.perMonth)
                    Toggle("Estimated", isOn: item.isEstimate)
                    Button("Delete", role: .destructive) { draft.entries.removeAll { $0.id == entry.id } }
                } header: {
                    Text(entry.from == nil ? "At first" : "Later price")
                }
            }
            Section {
                Button("Add a price") { draft.entries.append(PricesDraft.Entry(from: draft.entries.isEmpty ? nil : .now)) }
            }
            Section {
                number("Per kWh fed in", $draft.feedIn)
            }
            Section {
                number("Heating oil per litre", $draft.oil)
            } footer: {
                Text("In euros. The oil price shows what the heating rod saves. Tap Save in the settings to use the prices.")
            }
        }
        .environment(\.timeZone, LocalDay.calendar.timeZone)
        .navigationTitle("Energy prices")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Not by position, because a deleted entry's controls are still read once afterwards.
    private func binding(_ entry: PricesDraft.Entry) -> Binding<PricesDraft.Entry> {
        Binding {
            draft.entries.first { $0.id == entry.id } ?? entry
        } set: { changed in
            if let index = draft.entries.firstIndex(where: { $0.id == entry.id }) { draft.entries[index] = changed }
        }
    }

    private func number(_ name: String, _ text: Binding<String>) -> some View {
        LabeledContent {
            TextField("€", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
        } label: {
            Text(name).fixedSize()
        }
    }

    private func hour(_ name: String, _ hour: Binding<Int>) -> some View {
        Picker(name, selection: hour) {
            ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
        }
    }
}
