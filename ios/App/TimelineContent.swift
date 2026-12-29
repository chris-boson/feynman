import FeynmanCore

/// What a timeline is about. The timeline itself only knows about time and a vertical axis.
@MainActor
protocol TimelineContent: AnyObject {
    var available: ClosedRange<LocalDay> { get }
    /// Called while the timeline moves, so it must not wait for anything.
    func prepare(_ viewport: Viewport)
    func scale(_ viewport: Viewport) -> TimelineScale
    /// The moment that a tap at this time selects.
    func place(at time: Double, in viewport: Viewport) -> Double?
}

struct TimelineScale {
    /// The axis changes smoothly between scales of the same unit only.
    let unit: String
    let range: ClosedRange<Double>
}
