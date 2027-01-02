import SwiftUI
import UIKit

/// Drag, pinch and tap on the timeline. SwiftUI's own gestures would keep the page around it from scrolling.
struct TimelineGestures: UIViewRepresentable {
    let model: TimelineModel
    /// The plot's share of the view.
    let plot: ClosedRange<CGFloat>

    func makeUIView(context: Context) -> TouchView { TouchView(model: model) }
    func updateUIView(_ view: TouchView, context: Context) { view.plot = plot }

    final class TouchView: UIView, UIGestureRecognizerDelegate {
        var plot: ClosedRange<CGFloat> = 0...1
        private let model: TimelineModel
        private let pan = UIPanGestureRecognizer()
        private let pinch = UIPinchGestureRecognizer()
        private var pinchTouches = 0
        private var pinchedTime = 0.0

        init(model: TimelineModel) {
            self.model = model
            super.init(frame: .zero)
            pan.maximumNumberOfTouches = 1
            pan.addTarget(self, action: #selector(panned))
            pinch.addTarget(self, action: #selector(pinched))
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            for recognizer in [pan, pinch, tap] {
                recognizer.delegate = self
                addGestureRecognizer(recognizer)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        private var plotWidth: CGFloat { max(1, plot.upperBound - plot.lowerBound) }
        private func share(_ x: CGFloat) -> Double { min(1, max(0, (x - plot.lowerBound) / plotWidth)) }

        /// A finger on a coasting timeline stops it.
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event)
            model.touch()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            model.release()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesCancelled(touches, with: event)
            // Also comes when a recognizer takes the touch over, which then reports the end itself.
            if !isMoving(pan), !isMoving(pinch) { model.release() }
        }

        private func isMoving(_ recognizer: UIGestureRecognizer) -> Bool { recognizer.state == .began || recognizer.state == .changed }

        @objc private func panned() {
            let seconds = -Double(pan.translation(in: self).x / plotWidth) * model.viewport.span
            pan.setTranslation(.zero, in: self)
            switch pan.state {
            case .began, .changed:
                model.touch()
                if !isMoving(pinch) { model.drag(by: seconds) }
            case .ended:
                guard !isMoving(pinch) else { return }
                model.release(velocity: -Double(pan.velocity(in: self).x / plotWidth) * model.viewport.span)
            default:
                if !isMoving(pinch) { model.release() }
            }
        }

        @objc private func pinched() {
            switch pinch.state {
            case .began, .changed:
                model.touch()
                // The middle jumps when a finger lifts.
                guard pinch.numberOfTouches >= 2 else { return pinchTouches = 0 }
                let share = share(pinch.location(in: self).x)
                if pinch.numberOfTouches != pinchTouches {
                    pinchTouches = pinch.numberOfTouches
                    pinchedTime = model.viewport.time(at: share)
                }
                model.zoom(by: Double(pinch.scale), keeping: pinchedTime, at: share)
                pinch.scale = 1
            default:
                pinchTouches = 0
                model.release()
            }
        }

        @objc private func tapped(_ tap: UITapGestureRecognizer) {
            model.tap(at: share(tap.location(in: self).x))
        }

        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard recognizer === pan else { return true }
            let velocity = pan.velocity(in: self)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
            // A short drag would otherwise count as a tap too.
            a.view === self && b.view === self && !(a is UITapGestureRecognizer) && !(b is UITapGestureRecognizer)
        }

        /// The page decides only after it is clear that the finger isn't moving sideways.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            recognizer === pan && other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
