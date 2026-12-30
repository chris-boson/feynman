#if DEBUG
import FeynmanCore
import SwiftUI

/// Lets the build machine point the app at simulated devices and photograph the widgets.
enum DebugLaunch {
    private static let environment = ProcessInfo.processInfo.environment

    static var showsWidgets: Bool { environment["FEYNMAN_SHOW_WIDGETS"] != nil }

    static var showsBlinds: Bool { environment["FEYNMAN_SHOW_BLINDS"] != nil }

    static var showsAir: Bool { environment["FEYNMAN_SHOW_AIR"] != nil }

    static var showsHeating: Bool { environment["FEYNMAN_SHOW_HEATING"] != nil }

    static var statisticsSpan: StatisticsSpan? { span("FEYNMAN_SHOW_STATISTICS") }

    static var airSpan: StatisticsSpan? { span("FEYNMAN_SHOW_AIR") }

    private static func span(_ name: String) -> StatisticsSpan? {
        let spans: [String: StatisticsSpan] = ["day": .day, "week": .week, "month": .month, "year": .year, "all": .all]
        return environment[name].flatMap { spans[$0] }
    }

    /// Stands in for Awair's cloud, with made-up values for the last 400 days.
    static let awairCloud: HTTPSend? = environment["FEYNMAN_AWAIR_CLOUD"] == nil ? nil : { @Sendable request in
        let url = request.url!
        guard url.path.contains("air-data") else {
            return (Data(#"{"devices":[{"name":"Living room","deviceType":"awair-element","deviceId":1},{"name":"Office","deviceType":"awair-element","deviceId":2}]}"#.utf8), 200)
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let isLatest = url.path.hasSuffix("latest"), now = Date.now.timeIntervalSince1970
        let from = isLatest ? now - 900 : try seconds(query, "from"), to = isLatest ? now : try seconds(query, "to")
        // The second one is in a colder room.
        let cooler = url.path.contains("/2/") ? 4.0 : 0
        let first = max(from, Date.now.timeIntervalSince1970 - 400 * 86400)
        let points = stride(from: (first / 900).rounded(.up) * 900, to: to, by: 900).map { time in
            let day = sin(time / 86400 * 2 * .pi), slow = sin(time / 86400 / 9), noise = sin(time / 1700)
            let values: [String: Double] = ["co2": 850 + 350 * day + 120 * slow + 60 * noise, "temp": 21.5 - cooler + day + slow, "humid": 48 + 6 * slow + 3 * day,
                          "voc": 240 + 150 * day + 60 * noise, "pm25": 8 + 5 * slow + 3 * noise]
            let sensors = values.map { #"{"comp":"\#($0)","value":\#($1)}"# }.joined(separator: ",")
            return #"{"timestamp":"\#(Date(timeIntervalSince1970: time).ISO8601Format())","score":\#(85 - 8 * day),"sensors":[\#(sensors)]}"#
        }
        return (Data(#"{"data":[\#(points.joined(separator: ","))]}"#.utf8), 200)
    }

    @Sendable private static func seconds(_ query: [URLQueryItem], _ name: String) throws -> Double {
        try Date(query.first { $0.name == name }?.value ?? "", strategy: .iso8601).timeIntervalSince1970
    }

    /// Stands in for Porsche: any e-mail works, "wrong" is a wrong password, and the picture says "abc".
    static let porsche: PorscheSend? = environment["FEYNMAN_PORSCHE"] == nil ? nil : { @Sendable request in
        try await PorscheSimulator.shared.answer(request)
    }

    /// Stands in for Viessmann. The boiler is already signed in and needs a while to change.
    static let viessmann: HTTPSend? = environment["FEYNMAN_VIESSMANN"] == nil ? nil : { @Sendable request in
        try await ViessmannSimulator.shared.answer(request)
    }

    /// Stands in for my-PV's cloud: the rod heats at noon, more so in summer. Any token works.
    static let rodCloud: HTTPSend? = environment["FEYNMAN_ROD_CLOUD"] == nil ? nil : { @Sendable request in
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func day(_ name: String) -> LocalDay { LocalDay(query.first { $0.name == name }!.value!)! }
        let first = max(day("beginDate").start, Date.now.timeIntervalSince1970 - 500 * 86400), last = min(day("endDate").adding(1).start, Date.now.timeIntervalSince1970)
        let entries = stride(from: (first / 900).rounded(.up) * 900, to: last, by: 900).map { time in
            let hour = Int(time / 900) % 96, summer = 0.5 - 0.5 * cos((time / 86400 / 365.25 + 0.03) * 2 * .pi), isWinter = summer < 0.35
            // The burner at four in winter, the rod before noon and the panels after it in summer.
            let power = !isWinter && (36..<48).contains(hour) ? Int(3000 * summer) : 0
            let water: Double = switch hour {
            case ..<16: 25
            case ..<22: isWinter ? 25 + 6 * Double(hour - 15) : 25
            case ..<36: isWinter ? 58 - 2.2 * Double(hour - 22) : 25
            case ..<48: isWinter ? 26 : 25 + 2 * Double(hour - 35)
            case ..<64: isWinter ? 26 : 49 + 0.8 * Double(hour - 47)
            default: (isWinter ? 26 : 62) - (isWinter ? 0 : 1.1 * Double(hour - 63))
            }
            return #""\#(Date(timeIntervalSince1970: time).ISO8601Format())":{"i_power":{"sum":\#(power / 4)},"i_temp1":{"mean":\#(Int(water * 10))}}"#
        }
        return (Data("{\(entries.joined(separator: ","))}".utf8), 200)
    }

    /// Three winters of a made-up house.
    static var oilLog: OilLog? {
        guard showsHeating, environment["FEYNMAN_DEVICE_HOST"] != nil else { return nil }
        let first = LocalDay(.now).adding(-1100)
        var meter = 1000.0
        var entries = [OilEntry(id: "level", day: first.adding(700), kind: .level, litres: 3000)]
        for week in 0..<157 {
            let day = first.adding(week * 7)
            entries.append(OilEntry(id: "\(week)", day: day, kind: .reading, litres: meter.rounded()))
            meter += 20 + 18 * cos(Double(day.month) / 6 * .pi)
        }
        return OilLog(entries: entries)
    }

    static func seedHosts() {
        guard let host = environment["FEYNMAN_DEVICE_HOST"] else { return }
        SharedStore.shared.save(
            DeviceHosts(inverter: host, password: environment["FEYNMAN_PASSWORD"] ?? "", heatingRod: environment["FEYNMAN_ROD_HOST"] ?? host, blinds: host)
        )
        if viessmann != nil {
            SharedStore.shared.boilerClientID = "simulated"
            SharedStore.shared.saveBoilerToken("simulated")
        }
        if rodCloud != nil {
            SharedStore.shared.saveRodToken("simulated")
            SharedStore.shared.rodSerial = "0000000000000000"
        }
        // Made up, with a change last month.
        SharedStore.shared.prices = EnergyPrices(
            tariffs: [
                Tariff(perKWh: 0.4, isEstimate: true),
                Tariff(from: LocalDay(.now).adding(-30), perKWh: 0.35, night: Tariff.Night(perKWh: 0.2, fromHour: 0, untilHour: 6), perMonth: 10),
            ],
            feedInPerKWh: 0.1
        )
    }
}

struct StatisticsGallery: View {
    let history: HistoryModel
    let span: StatisticsSpan

    var body: some View {
        ScrollView { StatisticsView(history: history, span: span).padding() }
            .background(Color(.systemGroupedBackground))
            .task { await history.run() }
    }
}

struct WidgetGallery: View {
    @State private var entry = EnergyEntry(date: .now, reading: nil, rod: nil, isStale: false, isConfigured: true, showsRod: true)

    var body: some View {
        VStack(spacing: 24) {
            SmallEnergyView(entry: entry).padding().frame(width: 158, height: 158).background(.background, in: .rect(cornerRadius: 22))
            MediumEnergyView(entry: entry).padding().frame(width: 338, height: 158).background(.background, in: .rect(cornerRadius: 22))
            SmallEnergyView(entry: EnergyEntry(date: .now, reading: entry.reading, rod: entry.rod, isStale: true, isConfigured: true, showsRod: true))
                .padding().frame(width: 158, height: 158).background(.background, in: .rect(cornerRadius: 22))
            RectangularEnergyView(entry: entry).frame(width: 160, height: 72)
            InlineEnergyView(entry: entry)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGray4))
        .task { entry = await EnergyEntry.load(store: .shared) }
    }
}
#endif
