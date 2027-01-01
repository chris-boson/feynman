import FeynmanCore
import SwiftUI

extension GraphicsContext {
    /// The mean as a line on the range around it, with gaps where nothing was measured.
    func drawCurve(_ points: [AirPoint], _ plot: TimelinePlot, _ color: Color, y: (Double) -> CGFloat) {
        for run in points.split(whereSeparator: { $0.mean == nil }) {
            var band = Path()
            band.addLines(run.map { CGPoint(x: plot.x($0.time), y: y($0.high)) } + run.reversed().map { CGPoint(x: plot.x($0.time), y: y($0.low)) })
            band.closeSubpath()
            fill(band, with: .color(color.opacity(0.25)))
            var line = Path()
            line.addLines(run.map { CGPoint(x: plot.x($0.time), y: y($0.mean!)) })
            stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }

    func drawSelection(_ selection: Double?, _ plot: TimelinePlot) {
        guard let selection else { return }
        var rule = Path()
        rule.move(to: CGPoint(x: plot.x(selection), y: plot.area.minY))
        rule.addLine(to: CGPoint(x: plot.x(selection), y: plot.area.maxY))
        stroke(rule, with: .color(.primary.opacity(0.6)), lineWidth: 1)
    }
}
