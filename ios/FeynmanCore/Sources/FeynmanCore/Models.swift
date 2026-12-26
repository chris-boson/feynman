import Foundation

public struct EnergyStats: Codable, Equatable, Sendable {
    public var solarWh: Double?
    public var houseWh: Double?
    public var boughtWh: Double?
    public var fedInWh: Double?
    public var batteryInWh: Double?
    public var batteryOutWh: Double?
    public var selfSufficiencyPercent: Double?

    public init(
        solarWh: Double? = nil, houseWh: Double? = nil, boughtWh: Double? = nil, fedInWh: Double? = nil,
        batteryInWh: Double? = nil, batteryOutWh: Double? = nil, selfSufficiencyPercent: Double? = nil
    ) {
        self.solarWh = solarWh
        self.houseWh = houseWh
        self.boughtWh = boughtWh
        self.fedInWh = fedInWh
        self.batteryInWh = batteryInWh
        self.batteryOutWh = batteryOutWh
        self.selfSufficiencyPercent = selfSufficiencyPercent
    }
}

public struct InverterState: Codable, Equatable, Sendable {
    public var solarW: Double?
    public var houseW: Double?
    /// Positive = import (verified), negative = export (assumed; see docs/home-energy-plan.md).
    public var gridW: Double?
    /// Positive = discharging.
    public var batteryW: Double?
    public var batteryPercent: Double?
    public var batteryCapacityWh: Double?
    public var today: EnergyStats?

    public init(
        solarW: Double? = nil, houseW: Double? = nil, gridW: Double? = nil, batteryW: Double? = nil,
        batteryPercent: Double? = nil, batteryCapacityWh: Double? = nil, today: EnergyStats? = nil
    ) {
        self.solarW = solarW
        self.houseW = houseW
        self.gridW = gridW
        self.batteryW = batteryW
        self.batteryPercent = batteryPercent
        self.batteryCapacityWh = batteryCapacityWh
        self.today = today
    }
}

public struct HeatingRodState: Codable, Equatable, Sendable {
    public var powerW: Double?
    public var waterTempC: Double?

    public init(powerW: Double? = nil, waterTempC: Double? = nil) {
        self.powerW = powerW
        self.waterTempC = waterTempC
    }
}

public struct Reading<State: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var state: State
    public var at: Date

    public init(state: State, at: Date) {
        self.state = state
        self.at = at
    }

    /// One missed answer doesn't make a device offline; the web version also waits 30 seconds.
    public func isCurrent(at now: Date = .now) -> Bool { now.timeIntervalSince(at) < 30 }
}
