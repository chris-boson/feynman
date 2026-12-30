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
    /// One for each chart, if several share the timeline.
    let ranges: [ClosedRange<Double>]

    init(unit: String, ranges: [ClosedRange<Double>]) {
        self.unit = unit
        self.ranges = ranges
    }

    init(unit: String, range: ClosedRange<Double>) { self.init(unit: unit, ranges: [range]) }
}
