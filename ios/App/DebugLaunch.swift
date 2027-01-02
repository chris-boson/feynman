#if DEBUG
import FeynmanCore
import SwiftUI

/// Lets the build machine point the app at simulated devices and photograph the widgets.
enum DebugLaunch {
    private static let environment = ProcessInfo.processInfo.environment

    /// How far down the statistics start, from 0 to 1.
    static var scroll: Double { environment["FEYNMAN_SCROLL"].flatMap(Double.init) ?? 0 }

    static var showsWidgets: Bool { environment["FEYNMAN_SHOW_WIDGETS"] != nil }

    static var showsBlinds: Bool { environment["FEYNMAN_SHOW_BLINDS"] != nil }
    /// Fits ios/ci/simulated-devices.mjs.
    static var weatherAccess: WeatherAccess? {
        environment["FEYNMAN_WEATHER"] == nil ? nil : WeatherAccess(key: (0..<1024).map { UInt8(($0 * 7 + 3) % 256) }, eui: 42)
    }

    /// Stands in for the weather archive, with made-up values.
    static let weatherArchive = WeatherArchive(place: WeatherArchive.Place(latitude: 0, longitude: 0)) { request in
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func day(_ name: String) -> LocalDay? { items.first { $0.name == name }?.value.flatMap { LocalDay($0) } }
        let today = LocalDay(.now), first = (day("start_date") ?? today.adding(-1)).start, last = (day("end_date") ?? today.adding(6)).adding(1).start
        let times = Array(stride(from: first, to: last, by: 3600))
        func wave(_ time: Double, _ period: Double) -> Double { sin(time / period * 2 * .pi) }
        let hourly: [String: Any] = [
            "time": times, "temperature_2m": times.map { 12 - 5 * wave($0, 86400) + 3 * wave($0, 11 * 86400) },
            "wind_gusts_10m": times.map { 7 + 3 * wave($0, 86400) + 3 * wave($0, 3.3 * 86400) },
            "precipitation": times.map { max(0, 2 * wave($0, 2.3 * 86400) + wave($0, 9 * 3600) - 1.5) },
        ]
        return (try JSONSerialization.data(withJSONObject: ["hourly": hourly]), 200)
    }

    static var showsAir: Bool { environment["FEYNMAN_SHOW_AIR"] != nil }

    static var showsNetwork: Bool { environment["FEYNMAN_SHOW_NETWORK"] != nil }

    /// Stands in for the internet.
    static var internetHost: String? { environment["FEYNMAN_INTERNET_HOST"] }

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

    /// Stands in for my-PV's values: the rod heats at noon, more so in summer.
    static var rodValues: [Int: RodSample]? {
        guard let kind = environment["FEYNMAN_ROD_VALUES"] else { return nil }
        let last = Int(Date.now.timeIntervalSince1970 / 900)
        return Dictionary(uniqueKeysWithValues: (last - 500 * 96..<last).map { slot -> (Int, RodSample) in
            let time = Double(slot) * 900
            let hour = Int(time / 900) % 96, summer = 0.5 - 0.5 * cos((time / 86400 / 365.25 + 0.03) * 2 * .pi), isWinter = summer < 0.35
            // The burner at four in winter, the rod before noon and the panels after it in summer.
            let power = !(36..<48).contains(hour) ? 0 : kind == "always" ? 1200 : isWinter ? 0 : Int(3000 * summer)
            let water: Double = switch hour {
            case ..<16: 25
            case ..<22: isWinter ? 25 + 6 * Double(hour - 15) : 25
            case ..<36: isWinter ? 58 - 2.2 * Double(hour - 22) : 25
            case ..<48: isWinter ? 26 : 25 + 2 * Double(hour - 35)
            case ..<64: isWinter ? 26 : 49 + 0.8 * Double(hour - 47)
            default: (isWinter ? 26 : 62) - (isWinter ? 0 : 1.1 * Double(hour - 63))
            }
            return (slot, RodSample(wattHours: Double(power / 4), waterC: water))
        })
    }

    /// So many winters of a made-up house that their labels would run into each other.
    static var oilLog: OilLog? {
        guard showsHeating, environment["FEYNMAN_DEVICE_HOST"] != nil else { return nil }
        let first = LocalDay(.now).adding(-6600)
        var meter = 1000.0
        var entries = [OilEntry(id: "level", day: first.adding(6200), kind: .level, litres: 3000)]
        for week in 0..<940 {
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
        if let router = environment["FEYNMAN_ROUTER_HOST"] { SharedStore.shared.routerHost = router }
        if let password = environment["FEYNMAN_ROUTER_PASSWORD"] { SharedStore.shared.saveRouterPassword(password) }
        if let deco = environment["FEYNMAN_DECO_HOST"] { SharedStore.shared.decoHost = deco }
        if let password = environment["FEYNMAN_DECO_PASSWORD"] { SharedStore.shared.saveDecoPassword(password) }
        if viessmann != nil {
            SharedStore.shared.boilerClientID = "simulated"
            SharedStore.shared.saveBoilerToken("simulated")
        }
        // Made up, with a change last month.
        SharedStore.shared.prices = EnergyPrices(
            tariffs: [
                Tariff(perKWh: 0.4, isEstimate: true),
                Tariff(from: LocalDay(.now).adding(-30), perKWh: 0.35, night: Tariff.Night(perKWh: 0.2, fromHour: 0, untilHour: 6), perMonth: 10),
            ],
            feedInPerKWh: 0.1, oilPerLitre: 1.2
        )
    }
}

struct StatisticsGallery: View {
    let history: HistoryModel
    let rod: RodModel
    let span: StatisticsSpan

    var body: some View {
        ScrollView { StatisticsView(history: history, span: span).padding() }
            .defaultScrollAnchor(UnitPoint(x: 0.5, y: DebugLaunch.scroll))
            .background(Color(.systemGroupedBackground))
            .task { await history.run() }
            .task { await rod.run() }
            .task(id: rod.revision) { await history.use(rod.history) }
            .task(id: history.revision) { await rod.use(history.flows, AirLevels()) }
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
