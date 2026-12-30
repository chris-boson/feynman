import Foundation

public enum GridDirection: Sendable { case importing, exporting, idle }
public enum BatteryDirection: Sendable { case charging, discharging, idle }

public struct CarEstimate: Equatable, Sendable {
    public let charging: Bool
    public let watts: Double?
}

/// Owner settings; defaults match src/lib/settings.ts.
public struct HouseSettings: Sendable {
    public var carDetectAboveW = 3800.0
    public var baseLoadW = 250.0
    public init() {}
}

/// What is happening right now, derived from the raw device values.
public struct EnergyNow: Sendable {
    // The heating rod regulates the grid point to about -50 W, so smaller readings are noise.
    static let activeW = 100.0

    public let inverter: InverterState
    public let rodW: Double?
    public let grid: GridDirection
    public let battery: BatteryDirection
    public let car: CarEstimate
    public let batteryKWhLeft: Double?

    public init(inverter i: InverterState, rodW: Double?, settings: HouseSettings = .init()) {
        inverter = i
        self.rodW = rodW

        let gridW = i.gridW ?? 0
        grid = abs(gridW) < Self.activeW ? .idle : gridW > 0 ? .importing : .exporting
        let batteryW = i.batteryW ?? 0
        battery = abs(batteryW) < Self.activeW ? .idle : batteryW > 0 ? .discharging : .charging

        let withoutRod = i.houseW.map { $0 - (rodW ?? 0) }
        if let load = withoutRod, load > settings.carDetectAboveW {
            car = CarEstimate(charging: true, watts: max(0, load - settings.baseLoadW))
        } else {
            car = CarEstimate(charging: false, watts: nil)
        }

        if let percent = i.batteryPercent, let capacity = i.batteryCapacityWh {
            batteryKWhLeft = percent / 100 * capacity / 1000
        } else {
            batteryKWhLeft = nil
        }
    }

    public var sentence: String {
        if inverter.solarW == nil && inverter.houseW == nil && inverter.gridW == nil { return "No live values" }
        let solarOn = (inverter.solarW ?? 0) >= Self.activeW
        var parts: [String]
        switch grid {
        case .exporting: parts = ["Exporting \(Format.power(inverter.gridW))"]
        case .importing: parts = ["Buying \(Format.power(inverter.gridW)) from the grid"]
        case .idle where battery == .discharging:
            parts = [solarOn ? "Solar and battery cover the house" : "Running on the battery"]
        case .idle: parts = [solarOn ? "Running on solar" : "Almost no power flowing"]
        }
        if car.charging { parts.append("car charging") }
        if battery == .charging { parts.append("battery charging \(Format.power(inverter.batteryW))") }
        if let rodW, rodW >= Self.activeW { parts.append("heating rod \(Format.power(rodW))") }
        return parts.joined(separator: ", ")
    }
}

public enum Format {
    /// "8.4 kW" from 1 kW up, "640 W" below. The sign is dropped; direction is shown separately.
    public static func power(_ watts: Double?) -> String {
        guard let watts else { return "–" }
        let size = abs(watts)
        return size >= 1000 ? String(format: "%.1f kW", size / 1000) : "\(Int(size.rounded())) W"
    }

    public static func energy(_ wattHours: Double?) -> String {
        guard let wattHours else { return "–" }
        let kWh = wattHours / 1000
        // A decimal place says nothing next to hundreds.
        let digits = abs(kWh) < 99.95 ? 1 : 0
        return kWh.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "en_US"))) + " kWh"
    }

    public static func litres(_ value: Double?) -> String {
        guard let value else { return "–" }
        return (value.rounded() + 0).formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_US"))) + " l"
    }

    public static func temperature(_ celsius: Double?) -> String {
        celsius.map { "\(Int($0.rounded())) °C" } ?? "–"
    }

    public static func money(_ euros: Double?) -> String {
        guard let euros else { return "–" }
        let digits = abs(euros) < 999.995 ? 2 : 0
        let size = abs(euros).formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "en_US")))
        return (euros <= -0.005 ? "−€" : "€") + size
    }

    public static func percent(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded())) %" } ?? "–"
    }
}
