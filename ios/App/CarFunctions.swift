import FeynmanCore
import SwiftUI

/// Warms up or cools down the car before a trip.
struct CarClimate: View {
    let car: CarState
    let sending: CarCommand?
    let ask: (CarCommand) -> Void
    @AppStorage("carClimateC") private var wanted = 21.0

    private var chosen: Double { min(max(wanted, car.climateRange.lowerBound), car.climateRange.upperBound) }

    var body: some View {
        if car.offers(.climateOn(celsius: chosen)) || car.isClimateOn {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Climate", systemImage: "thermometer.medium").font(.headline)
                    Spacer()
                    Text(state).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                if car.isClimateOn {
                    if car.offers(.climateOff) { CarButton(title: "Turn off", icon: "power", command: .climateOff, sending: sending, ask: ask) }
                } else {
                    Stepper(value: Binding(get: { chosen }, set: { wanted = $0 }), in: car.climateRange, step: 1) {
                        Text("Inside \(Format.temperature(chosen))").monospacedDigit()
                    }
                    .disabled(sending != nil)
                    CarButton(title: "Start", icon: "fan", command: .climateOn(celsius: chosen), sending: sending, ask: ask)
                }
            }
            .card()
        }
    }

    private var state: String {
        guard car.isClimateOn else { return car.climate == nil ? "" : "Off" }
        let name = car.climate == "HEATING" ? "Heating" : car.climate == "COOLING" ? "Cooling" : "On"
        let target = car.climateTargetC.map { " to \(Format.temperature($0))" } ?? ""
        let left = car.climateMinutesLeft.flatMap { $0 > 0 ? ", \(Int($0.rounded())) min left" : nil } ?? ""
        return name + target + left
    }
}

struct CarActions: View {
    let car: CarState
    let sending: CarCommand?
    let ask: (CarCommand) -> Void

    private struct Action {
        let title: String
        let icon: String
        let command: CarCommand
    }

    private var actions: [Action] {
        var actions: [Action] = []
        let plugged: [CarState.Plug] = [.charging, .waiting, .full, .connected]
        if plugged.contains(car.plug), !car.chargesDirectly { actions.append(Action(title: "Charge now", icon: "bolt.fill", command: .chargeNow)) }
        if car.chargesDirectly { actions.append(Action(title: "Follow schedule", icon: "calendar", command: .followSchedule)) }
        if car.isLocked == false { actions.append(Action(title: "Lock", icon: "lock.fill", command: .lock)) }
        actions.append(Action(title: "Flash lights", icon: "headlight.high.beam", command: .flash))
        return actions.filter { car.offers($0.command) }
    }

    var body: some View {
        if !actions.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                ForEach(actions, id: \.command) { CarButton(title: $0.title, icon: $0.icon, command: $0.command, sending: sending, ask: ask) }
            }
            .card()
        }
    }
}

/// Only for reading.
struct CarDetails: View {
    let car: CarState

    private struct Row {
        let name: String
        let value: String
        var isOff = false
    }

    private var rows: [Row] {
        var rows: [Row] = []
        if let isLocked = car.isLocked { rows.append(Row(name: "Doors", value: isLocked ? "Locked" : "Not locked", isOff: !isLocked)) }
        if let open = car.openParts { rows.append(Row(name: "Open", value: open.isEmpty ? "Nothing" : open.joined(separator: ", "), isOff: !open.isEmpty)) }
        for tire in car.tires ?? [] {
            let difference = tire.isOff ? String(format: " (%+.1f)", tire.difference ?? 0) : ""
            rows.append(Row(name: "\(tire.name) tyre", value: String(format: "%.1f bar", tire.bar) + difference, isOff: tire.isOff))
        }
        if let driven = car.odometerKm { rows.append(Row(name: "Driven", value: distance(driven))) }
        var service: [String] = []
        if let left = car.serviceKm, left > 0 { service.append(distance(left)) }
        if let left = car.serviceDays, left > 0 { service.append("\(Int(left)) days") }
        if !service.isEmpty { rows.append(Row(name: "Next service", value: "in " + service.joined(separator: " or "))) }
        return rows
    }

    var body: some View {
        if !rows.isEmpty {
            VStack(spacing: 10) {
                ForEach(rows, id: \.name) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.name).foregroundStyle(.secondary)
                        Spacer()
                        if row.isOff { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).accessibilityLabel("Check") }
                        Text(row.value).multilineTextAlignment(.trailing).monospacedDigit()
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
            .card()
        }
    }

    private func distance(_ km: Double) -> String { km.formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_US"))) + " km" }
}

private struct CarButton: View {
    let title: String
    let icon: String
    let command: CarCommand
    let sending: CarCommand?
    let ask: (CarCommand) -> Void

    var body: some View {
        Button { ask(command) } label: {
            Label(sending == command ? "Sending…" : title, systemImage: icon).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered).disabled(sending != nil)
    }
}

extension CarCommand {
    var target: Int? {
        if case .target(let percent) = self { return percent }
        return nil
    }

    var question: String {
        switch self {
        case .target(let percent): "Change the charging target to \(percent) %?"
        case .climateOn(let celsius): "Bring the car to \(Format.temperature(celsius))?"
        case .climateOff: "Turn the climate off?"
        case .chargeNow: "Charge now?"
        case .followSchedule: "Follow the car's schedule again?"
        case .lock: "Lock the car?"
        case .flash: "Flash the car's lights?"
        }
    }

    var confirmation: String {
        switch self {
        case .target(let percent): "Change to \(percent) %"
        case .climateOn: "Start"
        case .climateOff: "Turn off"
        case .chargeNow: "Charge now"
        case .followSchedule: "Follow the schedule"
        case .lock: "Lock"
        case .flash: "Flash"
        }
    }

    var warning: String {
        switch self {
        case .target: "This wakes the car. If it is plugged in, it may start or stop charging."
        case .climateOn: "This wakes the car and uses its battery, or the charger if it is plugged in."
        case .climateOff, .flash: "This wakes the car."
        case .chargeNow: "This wakes the car. It then charges up to its target without waiting for its schedule."
        case .followSchedule: "This wakes the car. It may stop charging until its schedule starts."
        case .lock: "This wakes the car. Make sure the key isn't inside."
        }
    }
}
