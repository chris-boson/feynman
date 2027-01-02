import Foundation

/// What besides the water tells what heated it: the sun, the temperature outside and how much electricity the house used.
public struct HeatConditions: Equatable, Sendable {
    /// Each quarter hour of some stretch, as the learned model needs it.
    struct Quarters {
        /// A part of the inputs for one day.
        struct Day {
            let slots: Range<Int>
            let solarKWh: Double?
            /// For the burner's hours on a day without readings. Nil where something isn't known.
            let burnerInputs: [Double]?
        }
        var inputs = HeatModel.Inputs()
        /// Smoothed over three days.
        var outdoorSlow: [Float] = []
        /// What the sun has brought since midnight, in kWh.
        var solarSoFar: [Float] = []
        var days: [Day] = []
    }

    private static let usualHouse = 10.0
    /// A day with fewer hours in the log says nothing about the whole day.
    private static let wholeDay = 20.0

    let sun: Sunshine
    private var firstHour = 0
    /// Mean kW. Nil where the log has a gap.
    private var solarKW: [Float?] = []
    private var solarKWh: [LocalDay: Double] = [:]
    private var houseKWh: [LocalDay: Double] = [:]
    private var firstOutdoor = 0
    private var outdoor: [Float?] = []

    public init() { sun = Sunshine() }

    public init(_ flows: FlowHistory, weather: AirLevels = AirLevels()) {
        sun = Sunshine(flows)
        firstHour = flows.hours.first
        solarKW = flows.hours.slots.map { $0.hours > 0 ? Float($0.amounts.solar / $0.hours / 1000) : nil }
        for day in flows.days where day.sum.hours > 0 || day.sum.stacked > 0 {
            let amounts = day.sum.amounts, isTotal = day.sum.hours == 0
            solarKWh[day.day] = amounts.solar / (isTotal ? PanelHeat.totalsShare : 1) / 1000
            if isTotal || day.sum.hours >= Self.wholeDay { houseKWh[day.day] = (amounts.house + amounts.rod) / 1000 }
        }
        firstOutdoor = weather.quarters.first
        // Not NaN, because that never equals itself.
        outdoor = weather.quarters.slots.map {
            let degrees = $0[WeatherMetric.temperature.rawValue]
            return degrees.isNaN ? nil : degrees
        }
    }

    func quarters(_ series: RodSeries) -> Quarters {
        let count = series.waterC.count, first = series.first
        var result = Quarters()
        guard count > 0 else { return result }
        result.inputs.water = series.waterC.map { $0 ?? .nan }
        result.inputs.rodKW = series.wattHours.map { ($0 ?? 0) * 3600 / Float(RodSeries.length) / 1000 }
        result.inputs.sun = Sunshine.heights(from: first, count: count)
        result.inputs.outdoor = outdoorTemperatures(first, count)
        result.inputs.outdoorDay = Self.smoothed(result.inputs.outdoor, hours: 24)
        result.outdoorSlow = Self.smoothed(result.inputs.outdoor, hours: 72)

        var days: [(day: LocalDay, slots: Range<Int>)] = [], day = LocalDay(seconds: Double(first) * RodSeries.length)
        while (days.last?.slots.upperBound ?? 0) < count {
            let next = day.adding(1)
            days.append((day, (days.last?.slots.upperBound ?? 0)..<min(count, Int(next.start / RodSeries.length) - first)))
            day = next
        }
        let house = knownHouse(days.map(\.day))
        let outdoorMeans = days.map { day in Double(result.inputs.outdoor[day.slots].reduce(0, +)) / Double(day.slots.count) }
        for (number, (day, slots)) in days.enumerated() {
            addClock(day, slots, first, to: &result)
            func mean(_ reach: Int) -> Float {
                let around = house[max(0, number - reach)...min(house.count - 1, number + reach)]
                return Float(around.reduce(0, +) / Double(around.count))
            }
            result.inputs.house += repeatElement(SIMD3(mean(0), mean(1), mean(3)), count: slots.count)
            addSun(day, slots, first, to: &result)
            result.days.append(Quarters.Day(slots: slots, solarKWh: solarKWh[day], burnerInputs: burnerInputs(number, day, house, outdoorMeans)))
        }
        return result
    }

    private func addClock(_ day: LocalDay, _ slots: Range<Int>, _ first: Int, to result: inout Quarters) {
        let zone = LocalDay.calendar.timeZone
        func offset(_ slot: Int) -> Int { zone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(first + slot) * RodSeries.length)) }
        let start = offset(slots.lowerBound), changes = start != offset(slots.upperBound - 1)
        for slot in slots {
            let seconds = (first + slot) * Int(RodSeries.length) + (changes ? offset(slot) : start)
            result.inputs.hour.append(Float(seconds % 86_400) / 3600)
        }
        result.inputs.isWeekend += repeatElement(LocalDay.calendar.isDateInWeekend(day.date), count: slots.count)
    }

    /// Without hours, as in the years before the log, a day's sum is spread like the light of a clear sky.
    private func addSun(_ day: LocalDay, _ slots: Range<Int>, _ first: Int, to result: inout Quarters) {
        let logged = slots.map { slot -> Float? in
            let hour = (first + slot) / 4 - firstHour
            return solarKW.indices.contains(hour) ? solarKW[hour] : nil
        }
        var power = logged.map { max(0, $0 ?? 0) }
        if logged.allSatisfy({ $0 == nil }), let total = solarKWh[day] {
            let light = slots.map { max(0, sin(result.inputs.sun[$0] * .pi / 180)) }, all = light.reduce(0, +) / 4
            if all > 0 { power = light.map { $0 / all * Float(total) } }
        }
        var sum: Float = 0
        for kilowatts in power {
            sum += kilowatts / 4
            result.solarSoFar.append(sum)
        }
        result.inputs.solarKW += power
    }

    /// Days without a value count like the one before them.
    private func knownHouse(_ days: [LocalDay]) -> [Double] {
        var last = days.lazy.compactMap { houseKWh[$0] }.first ?? Self.usualHouse
        return days.map { day in
            last = houseKWh[day] ?? last
            return last
        }
    }

    private func burnerInputs(_ number: Int, _ day: LocalDay, _ house: [Double], _ outdoorMeans: [Double]) -> [Double]? {
        guard let solar = solarKWh[day], !outdoor.isEmpty else { return nil }
        func use(_ offset: Int) -> Double { log(house[min(house.count - 1, max(0, number + offset))] + 1) }
        func temperature(_ offset: Int) -> Double { outdoorMeans[max(0, number + offset)] }
        let season = house[max(0, number - 45)...min(house.count - 1, number + 45)].sorted()
        let place = 0.15 * Double(season.count - 1), below = Int(place), above = min(season.count - 1, below + 1)
        let quiet = season[below] + (season[above] - season[below]) * (place - Double(below))
        return [temperature(0), temperature(-1), temperature(-2), solar, use(0), use(-1), use(1), use(-2), use(2), use(0) - log(quiet + 1)]
    }

    /// A straight line across holes, and the usual temperature of the season before and after all values.
    private func outdoorTemperatures(_ first: Int, _ count: Int) -> [Float] {
        var result = (0..<count).map { slot -> Float in
            let index = first + slot - firstOutdoor
            return outdoor.indices.contains(index) ? outdoor[index] ?? .nan : .nan
        }
        var last: Int?
        for index in result.indices where !result[index].isNaN {
            if let last, index - last > 1 {
                for hole in last + 1..<index { result[hole] = result[last] + (result[index] - result[last]) * Float(hole - last) / Float(index - last) }
            }
            last = index
        }
        for index in result.indices where result[index].isNaN {
            let days = Float(first + index) / 96
            result[index] = 9 - 9 * cos((days / 365.25 - 0.055) * 2 * .pi)
        }
        return result
    }

    private static func smoothed(_ values: [Float], hours: Float) -> [Float] {
        let part = 1 - exp(-0.25 / hours)
        var value = values.first ?? 0
        return values.map { next in
            value += part * (next - value)
            return value
        }
    }
}
