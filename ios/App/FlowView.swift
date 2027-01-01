import FeynmanCore
import SwiftUI

/// Solar on top, grid, house and battery in the middle, big consumers below.
struct FlowView: View {
    let now: EnergyNow
    let rod: HeatingRodState?
    let rodError: String?
    let showsRod: Bool
    let isLive: Bool
    /// The real car, if its owner has signed in.
    let car: CarModel?
    let openCar: () -> Void

    private enum Spot: Hashable { case solar, grid, house, battery, rod, car }
    private struct Flow { let from: Spot, to: Spot, color: Color }

    private static let rowHeight = 78.0
    private static let gap = 34.0

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack {
                ZStack {
                    ForEach(Array(flows.enumerated()), id: \.offset) { _, flow in
                        Path { path in
                            path.move(to: center(flow.from, width))
                            path.addLine(to: center(flow.to, width))
                        }
                        .stroke(flow.color, style: StrokeStyle(lineWidth: 4, dash: [8, 6]))
                    }
                    .accessibilityHidden(true)

                    node(.solar, "Solar", "sun.max.fill", Format.power(now.inverter.solarW), nil, .orange, width)
                    node(.grid, "Grid", "bolt.fill", Format.power(now.inverter.gridW), gridDetail, .blue, width)
                    node(.house, "House", "house.fill", Format.power(now.inverter.houseW), nil, .gray, width)
                    node(.battery, "Battery", "battery.75percent", Format.percent(now.inverter.batteryPercent), batteryDetail, .green, width)
                    if showsRod {
                        node(.rod, "Heating rod", "drop.fill", rodError == nil ? Format.power(rod?.powerW) : "–", rodDetail, .red, width)
                    }
                }
                // Otherwise the lines beneath the boxes shine through.
                .compositingGroup()
                .opacity(isLive ? 1 : 0.5)
                // Porsche answers away from home too.
                carNode(width)
            }
        }
        .frame(height: 3 * Self.rowHeight + 2 * Self.gap)
    }

    @ViewBuilder
    private func carNode(_ width: Double) -> some View {
        let power = !isLive ? "–" : now.car.charging ? Format.power(now.car.watts) : "off"
        if let car {
            Button(action: openCar) {
                box("Car (est.)", "car.fill", power, carDetail(car), .purple, width)
                    .overlay(alignment: .topTrailing) { Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary).padding(7) }
            }
            .buttonStyle(.plain)
            .position(center(.car, width))
            .accessibilityHint("Shows the car's battery and its charging target")
        } else {
            node(.car, "Car (est.)", "car.fill", power, nil, .purple, width)
        }
    }

    private func carDetail(_ car: CarModel) -> String {
        if let sending = car.sending { return "sending \(sending) %" }
        if car.error != nil { return "needs a look" }
        return car.reading?.state.batteryPercent.map { "battery \(Format.percent($0))" } ?? "details"
    }

    private var flows: [Flow] {
        var result: [Flow] = []
        let solarOn = (now.inverter.solarW ?? 0) >= 100
        if solarOn { result.append(Flow(from: .solar, to: .house, color: .orange)) }
        if now.grid == .exporting { result.append(Flow(from: solarOn ? .solar : .battery, to: .grid, color: solarOn ? .orange : .green)) }
        if now.grid == .importing { result.append(Flow(from: .grid, to: .house, color: .blue)) }
        if now.battery == .charging { result.append(Flow(from: solarOn ? .solar : .grid, to: .battery, color: solarOn ? .orange : .blue)) }
        if now.battery == .discharging { result.append(Flow(from: .battery, to: .house, color: .green)) }
        if showsRod, (now.rodW ?? 0) >= 100 { result.append(Flow(from: .house, to: .rod, color: .red)) }
        if now.car.charging { result.append(Flow(from: .house, to: .car, color: .purple)) }
        return result
    }

    private func center(_ spot: Spot, _ width: Double) -> CGPoint {
        let (x, row): (Double, Double) = switch spot {
        case .solar: (0.5, 0)
        case .grid: (1.0 / 6, 1)
        case .house: (0.5, 1)
        case .battery: (5.0 / 6, 1)
        case .rod: (0.3, 2)
        case .car: (showsRod ? 0.7 : 0.5, 2)
        }
        return CGPoint(x: x * width, y: Self.rowHeight / 2 + row * (Self.rowHeight + Self.gap))
    }

    private func node(_ spot: Spot, _ name: String, _ icon: String, _ value: String, _ detail: String?, _ color: Color, _ width: Double) -> some View {
        box(name, icon, value, detail, color, width).position(center(spot, width))
    }

    private func box(_ name: String, _ icon: String, _ value: String, _ detail: String?, _ color: Color, _ width: Double) -> some View {
        VStack(spacing: 2) {
            Label(name, systemImage: icon).font(.caption2).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
            Text(value).font(.headline).monospacedDigit()
            if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .padding(.horizontal, 6)
        .frame(width: width * 0.31, height: Self.rowHeight)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(color, lineWidth: 1.5) }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var gridDetail: String {
        switch now.grid {
        case .importing: "buying"
        case .exporting: "feeding in"
        case .idle: "idle"
        }
    }

    private var batteryDetail: String? {
        switch now.battery {
        case .charging: "\(Format.power(now.inverter.batteryW)) in"
        case .discharging: "\(Format.power(now.inverter.batteryW)) out"
        case .idle: now.batteryKWhLeft.map { String(format: "%.1f kWh left", $0) }
        }
    }

    private var rodDetail: String? {
        rodError != nil ? "offline" : rod?.waterTempC.map { "water \(Format.temperature($0))" }
    }
}
