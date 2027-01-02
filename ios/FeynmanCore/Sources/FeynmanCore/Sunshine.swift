import Foundation

/// When there was enough sun to warm the water. The solar power system on the same house serves as the sunshine meter.
public struct Sunshine: Equatable, Sendable {
    private static let brightW = 600.0
    // Without hours, as in the years before the log. Agrees with them for about 98 % of the quarter hours.
    private static let sunnyDay = 5
    private static let highDegrees = 10.0

    private var firstHour = 0
    /// Nil where the log has a gap.
    private var hours: [Bool?] = []
    /// Whole kWh, so that today's sum doesn't change everything every few minutes.
    private var days: [LocalDay: Int] = [:]

    public init() {}

    public init(_ flows: FlowHistory) {
        firstHour = flows.hours.first
        hours = flows.hours.slots.map { $0.hours > 0 ? $0.amounts.solar / $0.hours >= Self.brightW : nil }
        let logStart = flows.totalsEnd ?? -.infinity
        for day in flows.days where day.sum.hours > 0 || day.sum.stacked > 0 {
            days[day.day] = Int(day.sum.amounts.solar / (day.start < logStart ? PanelHeat.totalsShare : 1) / 1000)
        }
    }

    func reached(_ time: Double) -> Bool {
        let hour = Int((time / 3600).rounded(.down))
        // The panels stay warm for a while.
        let known = [hour, hour - 1].compactMap { bright($0) }
        if !known.isEmpty { return known.contains(true) }
        // Where nothing is known about a day, only its darkness counts.
        return Self.height(at: time) >= Self.highDegrees && days[LocalDay(seconds: time)].map { $0 >= Self.sunnyDay } ?? true
    }

    private func bright(_ hour: Int) -> Bool? {
        let index = hour - firstHour
        return hours.indices.contains(index) ? hours[index] : nil
    }

    /// The sun's height in degrees, for a rounded place.
    static func height(at time: Double) -> Double { height(at: time, dayOfYear(time)) }

    /// In the middle of each quarter hour. Asking the calendar every time would take far longer than the rest.
    static func heights(from first: Int, count: Int) -> [Float] {
        var day = Int.min, number = 0.0
        return (first..<first + count).map { slot in
            let time = (Double(slot) + 0.5) * RodSeries.length
            if slot / 96 != day {
                day = slot / 96
                number = dayOfYear(time)
            }
            return Float(height(at: time, number))
        }
    }

    private static func dayOfYear(_ time: Double) -> Double { Double(utc.ordinality(of: .day, in: .year, for: Date(timeIntervalSince1970: time))!) }

    private static func height(at time: Double, _ day: Double) -> Double {
        let latitude = 48 * Double.pi / 180, longitude = 8.0
        let midnight = (time / 86_400).rounded(.down) * 86_400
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
