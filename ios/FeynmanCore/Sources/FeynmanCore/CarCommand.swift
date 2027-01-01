import Foundation

/// What the app can ask the car to do. Each one wakes the car.
public enum CarCommand: Equatable, Hashable, Sendable {
    case target(Int), climateOn(celsius: Double), climateOff, chargeNow, followSchedule, lock, flash

    /// Porsche's name for it.
    public var key: String {
        switch self {
        case .target: "CHARGING_SETTINGS_EDIT"
        case .climateOn: "REMOTE_CLIMATIZER_START"
        case .climateOff: "REMOTE_CLIMATIZER_STOP"
        case .chargeNow: "DIRECT_CHARGING_START"
        case .followSchedule: "DIRECT_CHARGING_STOP"
        case .lock: "LOCK"
        case .flash: "HONK_FLASH"
        }
    }

    static let keys = [
        "CHARGING_SETTINGS_EDIT", "REMOTE_CLIMATIZER_START", "REMOTE_CLIMATIZER_STOP", "DIRECT_CHARGING_START", "DIRECT_CHARGING_STOP", "LOCK", "HONK_FLASH",
    ]

    /// Nil for values that no car would accept.
    var payload: [String: Any]? {
        switch self {
        case .target(let percent):
            return PorscheClient.targets.contains(percent) ? ["targetSoc": percent, "spin": NSNull()] : nil
        case .climateOn(let celsius):
            guard CarState.climateLimits.contains(celsius) else { return nil }
            // The seats stay off.
            let zones = ["frontLeft": false, "frontRight": false, "rearLeft": false, "rearRight": false]
            return ["climateZonesEnabled": zones, "targetTemperature": celsius + 273.15, "spin": NSNull()]
        case .climateOff: return [:]
        case .chargeNow, .followSchedule, .lock: return ["spin": NSNull()]
        case .flash: return ["mode": "FLASH", "spin": NSNull()]
        }
    }
}
