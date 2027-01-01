import FeynmanCore
import SwiftUI

/// Mobile signal, data use and who used it.
struct RouterSection: View {
    let model: RouterModel
    /// Then it's no news that the router doesn't know them.
    let seesDevicesElsewhere: Bool
    let openSettings: () -> Void
    @State private var showsAll = false

    private static let shortList = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Mobile connection").font(.headline)
                Spacer()
                if model.isReading { ProgressView() }
            }
            if !model.hasPassword {
                Text("With the router's password, the app shows the mobile signal and how much data each device uses. It only reads.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Enter it in the settings", action: openSettings)
            }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
            }
            if let reading = model.reading {
                mobile(reading.state)
                Text("Read \(reading.at.formatted(.relative(presentation: .named))). Pull down to read again.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .card()
        if let report = model.reading?.state, report.devices != nil || !seesDevicesElsewhere { usage(report) }
        if let log = model.log, !log.rows.isEmpty { UsageHistoryView(log: log) }
    }

    @ViewBuilder private func mobile(_ report: RouterReport) -> some View {
        row("Signal", report.signal?.name ?? "Unknown", note: [
            report.strength.map { "\($0) dBm" }, report.quality.map { "quality \($0) dB" },
        ].compactMap { $0 }.joined(separator: ", "))
        if let network = report.network {
            Divider()
            row("Network", network)
        }
        if let used = report.used {
            Divider()
            row("Data used", Self.bytes(used), note: "As counted by the router, until it starts again from zero")
        }
    }

    private func usage(_ report: RouterReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Data use by device").font(.headline)
            if let devices = report.devices {
                let most = devices.first?.total ?? 1
                ForEach(showsAll ? devices : Array(devices.prefix(Self.shortList))) { device in
                    DeviceUse(device: device, share: device.total / max(most, 1))
                }
                if devices.count > Self.shortList {
                    Button(showsAll ? "Show fewer" : "Show all \(devices.count)") { showsAll.toggle() }
                }
                if report.seesAccessPoints {
                    Text("Most of it goes through the Decos. The router counts it for them and can't tell the devices on their Wi-Fi apart.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if report.countsTooLittle {
                    Text("The devices add up to much less than the router's total, so it doesn't count everything by device.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text(Self.explanation(report.gap))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private static func explanation(_ gap: RouterReport.Gap?) -> String {
        switch gap {
        case .switchedOff: "Counting by device is switched off in the router. You can switch it on in the router's own settings, and the app shows it from then on."
        case .empty: "The app asked the router, but its list of devices is empty. It may have to be switched on in the router's own settings, if it offers it."
        case .unanswered: "This router doesn't answer the question how much each device uses."
        case nil: "The router doesn't report this."
        }
    }

    private func row(_ name: String, _ value: String, note: String = "") -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    static func bytes(_ count: Double) -> String { Int64(count).formatted(.byteCount(style: .decimal, spellsOutZero: false)) }
}

private struct DeviceUse: View {
    let device: RouterReport.Device
    let share: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).lineLimit(2)
                Spacer(minLength: 8)
                Text(RouterSection.bytes(device.total)).foregroundStyle(.secondary).monospacedDigit()
            }
            GeometryReader { geometry in
                Capsule().fill(Color.accentColor).frame(width: max(2, geometry.size.width * share))
            }
            .frame(height: 4)
            Text("\(RouterSection.bytes(device.received)) received, \(RouterSection.bytes(device.sent)) sent")
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var name: String {
        if device.names.isEmpty { return "Unknown device" }
        return device.names.formatted(.list(type: .and)) + (device.names.count > 1 ? " together" : "")
    }
}

private extension RouterReport.Signal {
    var name: String {
        switch self {
        case .excellent: "Excellent"
        case .good: "Good"
        case .fair: "Fair"
        case .weak: "Weak"
        }
    }
}
