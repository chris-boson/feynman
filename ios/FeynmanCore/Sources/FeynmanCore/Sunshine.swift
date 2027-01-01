import Foundation

/// When there was enough sun to warm the water. The solar power system on the same house serves as the sunshine meter.
public struct Sunshine: Equatable, Sendable {
    private static let brightW = 600.0
    // Without hours, as in the years before the log. Agrees with them for about 98 % of the quarter hours.
    private static let sunnyDayWh = 5000.0
    private static let highDegrees = 10.0

    private var firstHour = 0
    /// Nil where the log has a gap.
    private var hours: [Bool?] = []
    private var days: [LocalDay: Bool] = [:]

    public init() {}

    public init(_ flows: FlowHistory) {
        firstHour = flows.hours.first
        hours = flows.hours.slots.map { $0.hours > 0 ? $0.amounts.solar / $0.hours >= Self.brightW : nil }
        let logStart = flows.totalsEnd ?? -.infinity
        for day in flows.days where day.sum.hours > 0 || day.sum.stacked > 0 {
            days[day.day] = day.sum.amounts.solar / (day.start < logStart ? PanelHeat.totalsShare : 1) >= Self.sunnyDayWh
        }
    }

    func reached(_ time: Double) -> Bool {
        let hour = Int((time / 3600).rounded(.down))
        // The panels stay warm for a while.
        let known = [hour, hour - 1].compactMap { bright($0) }
        if !known.isEmpty { return known.contains(true) }
        // Where nothing is known about a day, only its darkness counts.
        return Self.height(at: time) >= Self.highDegrees && days[LocalDay(seconds: time)] ?? true
    }

    private func bright(_ hour: Int) -> Bool? {
        let index = hour - firstHour
        return hours.indices.contains(index) ? hours[index] : nil
    }

    /// The sun's height in degrees, for a rounded place.
    static func height(at time: Double) -> Double {
        let latitude = 48 * Double.pi / 180, longitude = 8.0
        let midnight = (time / 86_400).rounded(.down) * 86_400
        let day = Double(utc.ordinality(of: .day, in: .year, for: Date(timeIntervalSince1970: time))!)
        let tilt = -23.44 * cos(2 * .pi / 365 * (day + 10)) * .pi / 180
        let angle = 15 * ((time - midnight) / 3600 + longitude / 15 - 12) * .pi / 180
        return asin(sin(latitude) * sin(tilt) + cos(latitude) * cos(tilt) * cos(angle)) * 180 / .pi
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()
}
