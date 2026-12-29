import FeynmanCore
import SwiftUI

extension AirMetric {
    var name: String {
        switch self {
        case .score: "Awair score"
        case .co2: "CO₂"
        case .temperature: "Temperature"
        case .humidity: "Humidity"
        case .voc: "Chemicals (VOC)"
        case .fineDust: "Fine dust (PM2.5)"
        }
    }

    var icon: String {
        switch self {
        case .score: "aqi.medium"
        case .co2: "wind"
        case .temperature: "thermometer.medium"
        case .humidity: "humidity"
        case .voc: "flask"
        case .fineDust: "aqi.low"
        }
    }

    var unit: String {
        switch self {
        case .score: ""
        case .co2: "ppm"
        case .temperature: "°C"
        case .humidity: "%"
        case .voc: "ppb"
        case .fineDust: "µg/m³"
        }
    }

    func text(_ value: Double) -> String {
        let number = self == .temperature ? String(format: "%.1f", value) : "\(Int(value.rounded()))"
        return unit.isEmpty ? number : "\(number) \(unit)"
    }
}

extension AirRating {
    var name: String {
        switch self {
        case .good: "Good"
        case .fair: "Fair"
        case .poor: "Poor"
        }
    }

    var icon: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .fair: "exclamationmark.circle.fill"
        case .poor: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .good: .green
        case .fair: .orange
        case .poor: .red
        }
    }
}
