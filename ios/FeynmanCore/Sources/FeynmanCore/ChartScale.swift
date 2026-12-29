public enum ChartScale {
    /// The top of a chart that fits the value, and round steps below it.
    public static func fitting(_ highest: Double) -> (top: Double, step: Double) {
        let step = [0.25, 0.5, 1, 2, 2.5, 5, 10, 20, 25, 50, 100, 200, 250, 500].first { highest <= $0 * 4 } ?? 1000
        return (max(1, (highest / step).rounded(.up)) * step, step)
    }
}
