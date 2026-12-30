import UIKit

/// Calls back before every frame, up to 120 times a second, for as long as something moves.
@MainActor
final class FrameClock: NSObject {
    /// Gets the seconds since the last frame, and returns false when nothing moves any more.
    var onFrame: (Double) -> Bool = { _ in false }
    private var link: CADisplayLink?

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        if !onFrame(link.targetTimestamp - link.timestamp) {
            link.invalidate()
            self.link = nil
        }
    }
}
