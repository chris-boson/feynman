import FeynmanCore
import SwiftUI

/// Draws the part of a timeline between its axes.
protocol TimelineDrawing {
    var unit: String { get }
    /// What the vertical axis names, and where.
    func ticks(_ range: ClosedRange<Double>) -> [TimelineTickMark]
    /// Labels for a second axis, evenly spread from bottom to top, and their unit.
    var trailingLabels: [String] { get }
    var trailingUnit: String { get }
    func draw(_ context: GraphicsContext, _ plot: TimelinePlot)
}

struct TimelineTickMark {
    let position: Double
    let value: Double
}

extension TimelineDrawing {
    var trailingLabels: [String] { [] }
    var trailingUnit: String { "" }
}

/// One with an even axis.
protocol SteppedDrawing: TimelineDrawing {
    var step: Double { get }
}

extension SteppedDrawing {
    func ticks(_ range: ClosedRange<Double>) -> [TimelineTickMark] {
        ChartScale.ticks(range, step: step).map { TimelineTickMark(position: $0, value: $0) }
    }
}

/// Turns times and values into places.
struct TimelinePlot {
    let area: CGRect
    let viewport: Viewport
    let range: ClosedRange<Double>

    func x(_ time: Double) -> CGFloat { area.minX + area.width * viewport.share(of: time) }
    func y(_ value: Double) -> CGFloat {
        area.maxY - area.height * (value - range.lowerBound) / max(range.upperBound - range.lowerBound, .ulpOfOne)
    }
}

/// A history as one strip. Drawn directly, because Swift Charts needs more than a frame's time for this many values.
struct TimelineChart<Drawing: TimelineDrawing>: View {
    let model: TimelineModel
    /// Which of the timeline's axes it uses, if several charts share the timeline.
    var lane = 0
    var height: CGFloat = 240
    /// Room for a second axis. The same at every zoom level, because the chart would jump otherwise.
    var right: CGFloat = 10
    /// Runs for every frame.
    let drawing: (Viewport, ClosedRange<Double>) -> Drawing

    private let left: CGFloat = 32, above: CGFloat = 18, below: CGFloat = 22

    var body: some View {
        // Read here, because what the canvas reads while drawing isn't observed.
        let viewport = model.viewport, range = model.ranges.indices.contains(lane) ? model.ranges[lane] : 0...1
        let drawing = self.drawing(viewport, range)
        Canvas { context, size in
            let area = CGRect(x: left, y: above, width: size.width - left - right, height: size.height - above - below)
            let plot = TimelinePlot(area: area, viewport: viewport, range: range)
            drawValueAxis(context, plot, drawing)
            drawTimeAxis(context, plot, end: size.width)
            context.clip(to: Path(area))
            drawing.draw(context, plot)
        }
        .overlay {
            GeometryReader { geometry in
                TimelineGestures(model: model, plot: left...max(left + 1, geometry.size.width - right))
            }
        }
        .frame(height: height)
        // Up to the card's edges.
        .padding(.horizontal, -CardLayout.padding)
    }

    private func label(_ text: String, strong: Bool = false) -> Text {
        Text(text).font(.system(size: 10, weight: strong ? .semibold : .regular)).foregroundStyle(strong ? Color.primary : Color.secondary)
    }

    private func drawValueAxis(_ context: GraphicsContext, _ plot: TimelinePlot, _ drawing: Drawing) {
        let area = plot.area
        context.draw(label(drawing.unit), at: CGPoint(x: 6, y: 0), anchor: .topLeading)
        for tick in drawing.ticks(plot.range) {
            let y = plot.y(tick.position)
            var line = Path()
            line.move(to: CGPoint(x: area.minX, y: y))
            line.addLine(to: CGPoint(x: area.maxX, y: y))
            context.stroke(line, with: .color(.primary.opacity(0.12)), lineWidth: 0.5)
            context.draw(label(tick.value.formatted(.number.notation(tick.value < 10_000 ? .automatic : .compactName).precision(.fractionLength(0...2)))), at: CGPoint(x: area.minX - 4, y: y), anchor: .trailing)
        }
        context.draw(label(drawing.trailingUnit), at: CGPoint(x: area.maxX + 4, y: 0), anchor: .topLeading)
        for (index, text) in drawing.trailingLabels.enumerated() {
            let y = area.maxY - area.height * Double(index) / Double(drawing.trailingLabels.count - 1)
            context.draw(label(text), at: CGPoint(x: area.maxX + 4, y: y), anchor: .leading)
        }
    }

    private func drawTimeAxis(_ context: GraphicsContext, _ plot: TimelinePlot, end: CGFloat) {
        let area = plot.area
        let ticks = TimelineTick.ticks(for: plot.viewport)
        var taken: [ClosedRange<CGFloat>] = []
        // The major ones first, because the others make way for them.
        for tick in ticks.filter(\.isMajor) + ticks.filter({ !$0.isMajor }) {
            let x = plot.x(tick.time)
            var line = Path()
            line.move(to: CGPoint(x: x, y: tick.isMajor ? area.minY : area.maxY))
            line.addLine(to: CGPoint(x: x, y: area.maxY + 4))
            context.stroke(line, with: .color(.primary.opacity(0.3)), lineWidth: 0.5)
            let text = context.resolve(label(tick.label, strong: tick.isMajor))
            let width = text.measure(in: CGSize(width: 200, height: 20)).width
            // Beside its line. A label that no longer fits would run into the margin.
            guard x + width + 4 <= end, !taken.contains(where: { $0.overlaps(x...x + width + 4) }) else { continue }
            if tick.isMajor { taken.append(x...x + width + 4) }
            context.draw(text, at: CGPoint(x: x + 2, y: area.maxY + 6), anchor: .topLeading)
        }
    }
}

struct EnergyDrawing: SteppedDrawing {
    let detail: Detail
    let viewport: Viewport
    let step: Double
    let flows: FlowHistory
    let fine: FineSeries
    let subject: UsageSubject
    let selection: Double?

    var unit: String { detail.isPower ? "kW" : "kWh" }
    var trailingLabels: [String] { detail.isPower ? ["0", "25", "50", "75", "100"] : [] }
    var trailingUnit: String { detail.isPower ? "%" : "" }

    func draw(_ context: GraphicsContext, _ plot: TimelinePlot) {
        if detail.isPower { drawPower(context, plot) } else { drawBars(context, plot) }
    }

    /// The lower four areas add up to all use; charging and feed-in lie on top of it.
    private func drawPower(_ context: GraphicsContext, _ plot: TimelinePlot) {
        let points = flows.power(detail, in: viewport, fine: fine)
        for run in points.split(whereSeparator: { $0.watts == nil }) {
            let xs = run.map { plot.x($0.time) }
            var levels: [[CGFloat]] = []
            var sums = run.map { _ in 0.0 }
            for part in PowerFlow.all.indices {
                for (index, point) in run.enumerated() { sums[index] += Double(point.watts![part]) / 1000 }
                levels.append(sums.map { plot.y($0) })
            }
            // From the top down, each one down to the axis, so that no seams show between them.
            for part in PowerFlow.all.indices.reversed() {
                var area = line(xs, levels[part])
                area.addLine(to: CGPoint(x: xs.last!, y: plot.area.maxY))
                area.addLine(to: CGPoint(x: xs.first!, y: plot.area.maxY))
                area.closeSubpath()
                context.fill(area, with: .color(PowerFlow.all[part].color))
            }
            // Nobody can tell which source the car used, so it lies over the topmost ones without hiding them. The rod isn't one.
            let above = run.map { min($0.carW, Double($0.watts![2] + $0.watts![3])) }
            let below = zip(run, above).map { $0.carW - $1 }
            var car = Path()
            for (level, watts) in [(3, above), (0, below)] {
                for part in watts.indices.split(whereSeparator: { watts[$0] < 1 }) {
                    let top = part.map { CGPoint(x: xs[$0], y: levels[level][$0]) }
                    let bottom = part.map { CGPoint(x: xs[$0], y: levels[level][$0] + plot.y(0) - plot.y(watts[$0] / 1000)) }
                    car.addLines(top + bottom.reversed())
                    car.closeSubpath()
                }
            }
            context.hatch(car, in: plot)
            // The rod's purple and the battery's blue look alike to some colorblind people.
            let points = Array(run)
            for part in points.indices.split(whereSeparator: { (points[$0].rodW ?? 0) < 1 || points[$0].watts![2] < 1 }) {
                context.stroke(line(part.map { xs[$0] }, part.map { levels[1][$0] }), with: .color(Color(.secondarySystemGroupedBackground)), lineWidth: 1)
            }
            context.stroke(line(xs, levels[3]), with: .color(.primary), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        for run in points.split(whereSeparator: { $0.batteryPercent == nil }) {
            let path = line(run.map { plot.x($0.time) }, run.map { plot.area.maxY - plot.area.height * $0.batteryPercent! / 100 })
            context.stroke(path, with: .color(.level), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        if let end = flows.totalsEnd, viewport.start < end {
            let right = min(plot.area.maxX, plot.x(end))
            let day = LocalDay(seconds: end).text(.dateTime.day().month().year())
            let note = Text("Only daily totals before \(day)").font(.caption).foregroundStyle(Color.secondary)
            context.draw(note, in: CGRect(x: plot.area.minX + 8, y: plot.area.midY - 20, width: max(0, right - plot.area.minX - 16), height: 60))
        }
        if let selection {
            var rule = Path()
            rule.move(to: CGPoint(x: plot.x(selection), y: plot.area.minY))
            rule.addLine(to: CGPoint(x: plot.x(selection), y: plot.area.maxY))
            context.stroke(rule, with: .color(.primary.opacity(0.6)), lineWidth: 1)
        }
    }

    private func line(_ xs: [CGFloat], _ ys: [CGFloat]) -> Path {
        var path = Path()
        path.addLines(zip(xs, ys).map { CGPoint(x: $0, y: $1) })
        return path
    }

    private func drawBars(_ context: GraphicsContext, _ plot: TimelinePlot) {
        var car = Path()
        for bar in flows.bars(detail, in: viewport) {
            let left = plot.x(bar.start), width = plot.x(bar.end) - left
            let amounts = bar.sum.amounts
            let isFaded = selection.map { !(bar.start..<bar.end).contains($0) } ?? false
            var base = 0.0
            for part in subject.parts {
                let value = part.value(amounts) / 1000
                let rect = CGRect(x: left + width * 0.15, y: plot.y(base + value), width: width * 0.7, height: plot.y(base) - plot.y(base + value))
                context.fill(Path(rect), with: .color(part.color.opacity(isFaded ? 0.35 : 1)))
                let share = part.car(bar.sum) / 1000
                if share > 0 { car.addRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(rect.height, plot.y(0) - plot.y(share)))) }
                base += value
            }
        }
        context.hatch(car, in: plot)
    }
}

extension GraphicsContext {
    /// Stripes over a colored area, which stays visible between them.
    func hatch(_ path: Path, in plot: TimelinePlot) {
        guard !path.isEmpty else { return }
        let gap: CGFloat = 6, week = 7 * 86400.0, area = plot.area
        // Tied to a nearby time, so that the stripes move along with the area.
        let shift = plot.x((plot.viewport.start / week).rounded(.down) * week).truncatingRemainder(dividingBy: gap)
        var stripes = Path()
        for x in stride(from: area.minX - area.height - gap + shift, through: area.maxX + gap, by: gap) {
            stripes.move(to: CGPoint(x: x, y: area.maxY))
            stripes.addLine(to: CGPoint(x: x + area.height, y: area.minY))
        }
        var inside = self
        inside.clip(to: path)
        inside.stroke(stripes, with: .color(.white.opacity(0.6)), lineWidth: 1.5)
    }
}

/// One of the stacked areas of the power chart, in the order of `PowerPoint.watts`.
struct PowerFlow {
    let name: String
    let color: Color

    static let all = [
        PowerFlow(name: "Direct use", color: .direct),
        PowerFlow(name: "Heating rod", color: .rod),
        PowerFlow(name: "Battery discharging", color: .discharging),
        PowerFlow(name: "From the grid", color: .grid),
        PowerFlow(name: "Battery charging", color: .charging),
        PowerFlow(name: "Fed into the grid", color: .fedIn),
    ]
}

/// Passes news on to the timeline. A view of its own, so that a day loaded while dragging doesn't lay out the whole page again.
struct TimelineRefresher: View {
    let model: TimelineModel
    let revision: () -> Int

    var body: some View {
        Color.clear.onChange(of: revision()) { model.refresh() }
    }
}
