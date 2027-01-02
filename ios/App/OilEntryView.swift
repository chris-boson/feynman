import FeynmanCore
import SwiftUI

/// Adds or changes one entry.
struct OilEntryView: View {
    let oil: OilModel
    @State private var entry: OilEntry
    @State private var litres: String
    @State private var failed = false
    private let isNew: Bool
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    init(oil: OilModel, entry: OilEntry) {
        self.oil = oil
        isNew = !oil.log.entries.contains { $0.id == entry.id }
        _entry = State(initialValue: entry)
        _litres = State(initialValue: isNew ? "" : entry.litres.formatted(.number.grouping(.never).precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX"))))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $entry.kind) {
                        ForEach(OilEntry.Kind.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    DatePicker("Date", selection: Binding(get: { entry.day.date }, set: { entry.day = LocalDay($0) }), in: ...LocalDay(.now).date, displayedComponents: .date)
                        .environment(\.timeZone, LocalDay.calendar.timeZone)
                    LabeledContent(entry.kind.question) {
                        TextField("Litres", text: $litres).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($isTyping)
                    }
                    TextField("Note", text: $entry.note)
                } footer: {
                    if let last { Text("Last reading: \(last.litres.formatted()) l on \(last.day.text(.dateTime.day().month().year()))") }
                }
                if let warning { Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if !isNew {
                    Button("Delete this entry", role: .destructive) { if oil.delete(entry.id) { dismiss() } else { failed = true } }
                }
            }
            .navigationTitle(isNew ? "New entry" : "Change entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(warning == nil ? "Save" : "Save anyway") {
                        guard let typed else { return }
                        if oil.save(typed) { dismiss() } else { failed = true }
                    }
                    .disabled(typed == nil)
                }
            }
            .alert("The change couldn't be stored", isPresented: $failed) {}
            .onAppear { isTyping = isNew }
        }
    }

    private var typed: OilEntry? {
        guard let value = EnergyPrices.number(litres) else { return nil }
        var typed = entry
        typed.litres = value
        if isNew, typed.day == LocalDay(.now) { typed.time = Date.now.timeIntervalSince1970 }
        return typed
    }

    private var last: OilEntry? { entry.kind == .reading ? oil.log.entries.last { $0.kind == .reading && $0.id != entry.id } : nil }

    private var warning: String? {
        guard let typed, let other = oil.log.contradiction(to: typed) else { return nil }
        let isLower = other.day < typed.day
        return "The reading of \(other.day.text(.dateTime.day().month().year())) is \(other.litres.formatted()) l, so this one should be \(isLower ? "at least" : "at most") that. Check the number and the date."
    }
}

/// Every entry, newest first.
struct OilEntriesView: View {
    let oil: OilModel
    @State private var edited: OilEntry?

    var body: some View {
        List(oil.log.entries.reversed()) { entry in
            Button { edited = entry } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.day.text(.dateTime.day().month().year()))
                        if !entry.note.isEmpty { Text(entry.note).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(entry.litres.formatted()) l").monospacedDigit()
                        if entry.kind != .reading { Text(entry.kind.name).font(.caption).foregroundStyle(Color.oil) }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("All entries")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $edited) { OilEntryView(oil: oil, entry: $0) }
    }
}

private extension OilEntry.Kind {
    var name: String {
        switch self {
        case .reading: "Meter reading"
        case .delivery: "Oil delivery"
        case .level: "Level in the tank"
        }
    }

    var question: String {
        switch self {
        case .reading: "Meter"
        case .delivery: "Delivered"
        case .level: "In the tank"
        }
    }
}
