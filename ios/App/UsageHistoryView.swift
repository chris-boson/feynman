import Charts
import FeynmanCore
import SwiftUI

/// How much data was used since the app's first reading, in total or by one device.
struct UsageHistoryView: View {
    let log: UsageLog
    @State private var device: String?

    var body: some View {
        let points = log.curve(of: device)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Data use over time").font(.headline)
                Spacer()
                if !devices.isEmpty { picker }
            }
            if points.count > 1, let first = points.first, let last = points.last {
                Text("\(RouterSection.bytes(last.bytes)) since \(first.time.formatted(date: .abbreviated, time: .shortened))")
                    .font(.subheadline).foregroundStyle(.secondary)
                chart(points)
                Text("Each dot is a reading. Between two dots, only the amount is known, not when it was used.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("The curve begins with the second reading. The app reads when this tab is open.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var devices: [(key: String, name: String)] {
        let keys = Set(log.rows.flatMap(\.devices.keys))
        let named = keys.compactMap { key in log.names[key].map { (key: key, name: $0.formatted(.list(type: .and))) } }
        // The end of its address tells one nameless device from another.
        let others = keys.filter { log.names[$0] == nil }.map { (key: $0, name: "Unknown device \($0.suffix(4))") }
        return named.sorted { $0.name < $1.name } + others.sorted { $0.name < $1.name }
    }

    private var picker: some View {
        Picker("Device", selection: $device) {
            Text("All devices").tag(String?.none)
            ForEach(devices, id: \.key) { Text($0.name).tag(String?.some($0.key)) }
        }
        .pickerStyle(.menu)
        .lineLimit(1)
    }

    private func chart(_ points: [UsageLog.Point]) -> some View {
        Chart(points) { point in
            LineMark(x: .value("Time", point.time), y: .value("Used", point.bytes))
            PointMark(x: .value("Time", point.time), y: .value("Used", point.bytes)).symbolSize(points.count > 60 ? 0 : 24)
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel { if let bytes = value.as(Double.self) { Text(RouterSection.bytes(bytes)) } }
            }
        }
        .frame(height: 180)
        .accessibilityLabel("Data used since the first reading")
    }
}
