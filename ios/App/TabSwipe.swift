import SwiftUI
import UIKit

/// A sideways flick anywhere on the page, except where a finger already does something else sideways.
struct TabSwipe: UIViewRepresentable {
    let flicked: (_ steps: Int) -> Void

    func makeUIView(context: Context) -> SwipeView { SwipeView() }
    func updateUIView(_ view: SwipeView, context: Context) { view.flicked = flicked }

    final class SwipeView: UIView, UIGestureRecognizerDelegate {
        var flicked: (Int) -> Void = { _ in }
        private lazy var recognizers: [UISwipeGestureRecognizer] = [UISwipeGestureRecognizer.Direction.left, .right].map { direction in
            let recognizer = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            recognizer.direction = direction
            recognizer.delegate = self
            return recognizer
        }

        // Attached to the window, because this view lies behind the pages and never sees a touch.
        override func willMove(toWindow window: UIWindow?) {
            super.willMove(toWindow: window)
            for recognizer in recognizers {
                recognizer.view?.removeGestureRecognizer(recognizer)
                window?.addGestureRecognizer(recognizer)
            }
        }

        @objc private func swiped(_ recognizer: UISwipeGestureRecognizer) { flicked(recognizer.direction == .left ? 1 : -1) }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // Behind a sheet or a question, the page must stay.
            guard let window, window.rootViewController?.presentedViewController == nil else { return false }
            for responder in sequence(first: touch.view as UIResponder?, next: { $0?.next }) {
                if responder is TimelineGestures.TouchView || responder is UIControl || responder is UITabBar { return false }
                // There, swiping goes back.
                if let navigation = responder as? UINavigationController, navigation.viewControllers.count > 1 { return false }
            }
            return !SwipeShield.covers(touch.location(in: window), in: window)
        }

        // Scrolling up and down goes on beside it.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// Marks where a flick must not change the tab.
private struct SwipeShield: UIViewRepresentable {
    @MainActor private static let views = NSHashTable<UIView>.weakObjects()

    @MainActor static func covers(_ point: CGPoint, in window: UIWindow) -> Bool {
        views.allObjects.contains { $0.window === window && $0.convert($0.bounds, to: window).contains(point) }
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        Self.views.add(view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

extension View {
    func keepsSwipes() -> some View { background(SwipeShield()) }
}
