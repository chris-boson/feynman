import FeynmanCore
import SwiftUI

/// The energy history as one strip. Drawn directly, because Swift Charts needs more than a frame's time for this many values.
struct TimelineChart: View {
    let model: TimelineModel
    let showsBattery: Bool

    static let height: CGFloat = 240
    private static let left: CGFloat = 34, right: CGFloat = 36, above: CGFloat = 18, below: CGFloat = 22

    var body: some View {
        // Read here, because what the drawing closure reads isn't observed.
        let drawing = TimelineDrawing(
            viewport: model.viewport, top: model.top, flows: model.history.flows, fine: model.history.fine,
            subject: model.subject, showsBattery: showsBattery, selection: model.selection
        )
        Canvas { context, size in
            let plot = CGRect(
                x: Self.left, y: Self.above, width: size.width - Self.left - Self.right, height: size.height - Self.above - Self.below
            )
            drawing.draw(in: &context, plot: plot)
        }
        .overlay {
            GeometryReader { geometry in
                TimelineGestures(model: model, plot: Self.left...max(Self.left + 1, geometry.size.width - Self.right))
            }
        }
        .frame(height: Self.height)
    }
}

private struct TimelineDrawing {
    let viewport: Viewport
    let top: Double
    let flows: FlowHistory
    let fine: FineSeries
    let subject: UsageSubject
    let showsBattery: Bool
    let selection: Double?

    private var detail: Detail { Detail(span: viewport.span) }

    func draw(in context: inout GraphicsContext, plot: CGRect) {
        drawValueAxis(context, plot)
        drawTimeAxis(context, plot)
        var inside = context
        inside.clip(to: Path(plot))
        if detail.isPower { drawPower(inside, plot) } else { drawBars(inside, plot) }
    }

    private func x(_ time: Double, _ plot: CGRect) -> CGFloat { plot.minX + plot.width * viewport.share(of: time) }
    private func y(_ value: Double, _ plot: CGRect) -> CGFloat { plot.maxY - plot.height * value / top }

    private func label(_ text: String, strong: Bool = false) -> Text {
        Text(text).font(.system(size: 10, weight: strong ? .semibold : .regular)).foregroundStyle(strong ? Color.primary : Color.secondary)
    }

    private func drawValueAxis(_ context: GraphicsContext, _ plot: CGRect) {
        context.draw(label(detail.isPower ? "kW" : "kWh"), at: CGPoint(x: plot.minX - 6, y: 0), anchor: .topTrailing)
        let step = ChartScale.fitting(top * 0.999).step
        for value in stride(from: 0, through: top * 1.001, by: step) {
            let y = y(value, plot)
            var line = Path()
            line.move(to: CGPoint(x: plot.minX, y: y))
            line.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(line, with: .color(.primary.opacity(0.12)), lineWidth: 0.5)
            context.draw(label(value.formatted(.number.precision(.fractionLength(0...2)))), at: CGPoint(x: plot.minX - 6, y: y), anchor: .trailing)
        }
        guard detail.isPower, showsBattery else { return }
        for percent in stride(from: 0, through: 100, by: 25) {
            let y = plot.maxY - plot.height * Double(percent) / 100
            context.draw(label("\(percent) %"), at: CGPoint(x: plot.maxX + 5, y: y), anchor: .leading)
        }
    }

    private func drawTimeAxis(_ context: GraphicsContext, _ plot: CGRect) {
        for tick in TimelineTick.ticks(for: viewport) {
            let x = x(tick.time, plot)
            var line = Path()
            line.move(to: CGPoint(x: x, y: tick.isMajor ? plot.minY : plot.maxY))
            line.addLine(to: CGPoint(x: x, y: plot.maxY + 4))
            context.stroke(line, with: .color(.primary.opacity(tick.isMajor ? 0.25 : 0.3)), lineWidth: 0.5)
            let text = context.resolve(label(tick.label, strong: tick.isMajor))
            let width = text.measure(in: CGSize(width: 200, height: 20)).width
            // Beside its line. A label that no longer fits would run into the margin.
            guard x + width <= plot.maxX + 30 else { continue }
            context.draw(text, at: CGPoint(x: x + 2, y: plot.maxY + 6), anchor: .topLeading)
        }
    }

    /// The lower three areas add up to the house line; charging and feed-in lie on top of it.
    private func drawPower(_ context: GraphicsContext, _ plot: CGRect) {
        let points = flows.power(detail, in: viewport, fine: fine)
        for run in points.split(whereSeparator: { $0.watts == nil }) {
            let xs = run.map { x($0.time, plot) }
            var levels: [[CGFloat]] = []
            var sums = run.map { _ in 0.0 }
            for part in 0..<5 {
                for (index, point) in run.enumerated() { sums[index] += Double(point.watts![part]) / 1000 }
                levels.append(sums.map { y($0, plot) })
            }
            // From the top down, each one down to the axis, so that no seams show between them.
            for part in (0..<5).reversed() {
                var area = line(xs, levels[part])
                area.addLine(to: CGPoint(x: xs.last!, y: plot.maxY))
                area.addLine(to: CGPoint(x: xs.first!, y: plot.maxY))
                area.closeSubpath()
                context.fill(area, with: .color(PowerFlow.all[part].color))
            }
            context.stroke(line(xs, levels[2]), with: .color(.primary), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        if showsBattery {
            for run in points.split(whereSeparator: { $0.batteryPercent == nil }) {
                let path = line(run.map { x($0.time, plot) }, run.map { plot.maxY - plot.height * $0.batteryPercent! / 100 })
                context.stroke(path, with: .color(.level), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
        }
        if let selection {
            var rule = Path()
            rule.move(to: CGPoint(x: x(selection, plot), y: plot.minY))
            rule.addLine(to: CGPoint(x: x(selection, plot), y: plot.maxY))
            context.stroke(rule, with: .color(.primary.opacity(0.6)), lineWidth: 1)
        }
    }

    private func line(_ xs: [CGFloat], _ ys: [CGFloat]) -> Path {
        var path = Path()
        path.addLines(zip(xs, ys).map { CGPoint(x: $0, y: $1) })
        return path
    }

    private func drawBars(_ context: GraphicsContext, _ plot: CGRect) {
        for bar in flows.bars(detail, in: viewport) {
            let left = x(bar.start, plot), width = x(bar.end, plot) - left
            let amounts = bar.sum.amounts
            let isFaded = selection.map { !(bar.start..<bar.end).contains($0) } ?? false
            var base = 0.0
            for part in subject.parts {
                let value = part.value(amounts) / 1000
                let rect = CGRect(x: left + width * 0.15, y: y(base + value, plot), width: width * 0.7, height: plot.height * value / top)
                context.fill(Path(rect), with: .color(part.color.opacity(isFaded ? 0.35 : 1)))
                base += value
            }
        }
    }
}

/// One of the stacked areas of the power chart, in the order of `PowerPoint.watts`.
struct PowerFlow {
    let name: String
    let color: Color

    static let all = [
        PowerFlow(name: "Direct use", color: .direct),
        PowerFlow(name: "Battery discharging", color: .discharging),
        PowerFlow(name: "From the grid", color: .grid),
        PowerFlow(name: "Battery charging", color: .charging),
        PowerFlow(name: "Fed into the grid", color: .fedIn),
    ]
}
