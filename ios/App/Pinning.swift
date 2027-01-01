import SwiftUI

struct PinnedKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension View {
    /// Stays at the top of the scroll view while the section around it (`pinsInside`) is in sight.
    func pinnedToTop() -> some View {
        // Inside the modifier the order would get lost, and the charts would cover it.
        modifier(PinnedToTop()).zIndex(1)
    }

    func pinsInside() -> some View { coordinateSpace(.named(PinnedToTop.section)) }
}

// Not a lazy stack with pinned headers, because that would take the charts apart whenever they leave the screen.
private struct PinnedToTop: ViewModifier {
    nonisolated static let section = "pinning"
    private nonisolated static let margin: CGFloat = 8

    @State private var isPinned = false

    private nonisolated static func shift(_ proxy: GeometryProxy) -> CGFloat {
        let top = proxy.frame(in: .scrollView(axis: .vertical)).minY
        let room = (proxy.bounds(of: .named(section))?.maxY ?? .infinity) - proxy.size.height
        return min(max(0, margin - top), max(0, room))
    }

    func body(content: Content) -> some View {
        content
            .background {
                // Hides what scrolls past beside and above it.
                if isPinned { Color(.systemGroupedBackground).padding(.horizontal, -16).padding(.vertical, -Self.margin) }
            }
            .visualEffect { view, proxy in view.offset(y: Self.shift(proxy)) }
            .onGeometryChange(for: Bool.self) { Self.shift($0) > 0 } action: { isPinned = $0 }
            .preference(key: PinnedKey.self, value: isPinned)
    }
}
