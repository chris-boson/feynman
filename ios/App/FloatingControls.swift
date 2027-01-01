import SwiftUI

extension View {
    /// The tab bar already names the screen, so the title bar only took up room.
    func withoutTitleBar() -> some View {
        toolbar(.hidden, for: .navigationBar)
            // Keeps the clock readable while content scrolls beneath it.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0).background(Color(.systemGroupedBackground).opacity(0.9))
            }
    }

    func floatingSettings(_ open: @escaping () -> Void) -> some View {
        floating(.topTrailing) {
            Button(action: open) {
                Image(systemName: "gearshape").font(.body.weight(.medium))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: .circle)
            }
            .accessibilityLabel("Settings")
            .padding(FloatingControls.margin)
        }
    }

    /// Makes way while something is pinned to the top.
    func floating(_ alignment: Alignment, @ViewBuilder _ control: @escaping () -> some View) -> some View {
        modifier(FloatingControl(alignment: alignment, control: control))
    }
}

private struct FloatingControl<Control: View>: ViewModifier {
    let alignment: Alignment
    @ViewBuilder let control: () -> Control
    @State private var isHidden = false

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(PinnedKey.self) { pinned in
                Task { @MainActor in withAnimation(.easeInOut(duration: 0.15)) { isHidden = pinned } }
            }
            .overlay(alignment: alignment) { control().opacity(isHidden ? 0 : 1).disabled(isHidden).accessibilityHidden(isHidden) }
    }
}

enum FloatingControls {
    /// Puts them into the corners of the first card.
    static let margin = 22.0
    /// For content that would otherwise start beneath them.
    static let height = 56.0
    static let menuWidth = 130.0
}
