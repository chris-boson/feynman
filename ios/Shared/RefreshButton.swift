import AppIntents
import SwiftUI

/// Does nothing itself: iOS always loads a widget again after one of its buttons ran, whatever its daily budget.
struct RefreshWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh energy values"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult { .result() }
}

struct RefreshButton<Label: View>: View {
    @ViewBuilder let label: Label

    var body: some View {
        Button(intent: RefreshWidgetIntent()) { label.contentShape(.rect) }
            .buttonStyle(.plain)
            .accessibilityLabel("Refresh")
    }
}

struct RefreshIcon: View {
    var body: some View {
        Image(systemName: "arrow.clockwise").font(.caption.bold()).foregroundStyle(.primary.opacity(0.8))
    }
}
