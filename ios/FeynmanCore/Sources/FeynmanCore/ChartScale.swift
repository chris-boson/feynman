public enum ChartScale {
    /// The top of a chart that fits the value, and round steps below it.
    public static func fitting(_ highest: Double) -> (top: Double, step: Double) {
        let step = [0.25, 0.5, 1, 2, 2.5, 5, 10, 20, 25, 50, 100, 200, 250, 500].first { highest <= $0 * 4 } ?? 1000
        return (max(1, (highest / step).rounded(.up)) * step, step)
    }

    /// The multiples of the step in the range.
    public static func ticks(_ range: ClosedRange<Double>, step: Double) -> [Double] {
        let slack = step * 0.01
        let first = ((range.lowerBound - slack) / step).rounded(.up) * step + 0 // Turns -0 into 0.
        return Array(stride(from: first, through: range.upperBound + slack, by: step))
    }
}
