import XCTest
@testable import FeynmanCore

private func day(_ text: String) -> LocalDay { LocalDay(text)! }

/// The expected values come from the model's own code, for inputs that were made up.
final class HeatModelTests: XCTestCase {
    private struct Case: Decodable {
        struct Inputs: Decodable {
            let water: [Float?]
            let rod, solar, sun, out, out24, hour, weekend, house, house3, house7: [Float]
        }
        struct Period: Decodable {
            let days, hours, cold, heatingUp: Double
            let litres: Double?
        }
        let inputs: Inputs
        let day: [Int]
        let burner, heatingUp, rodKW: [Float]
        let panels: [Double]
        let periods: [Period]
        let litres: [Double]
        let days: [[Double]]
        let burnerDays: [Double]
        let rodInputs: [[Double]]
        let rodDays: [Double]

        var modelInputs: HeatModel.Inputs {
            var all = HeatModel.Inputs()
            all.water = inputs.water.map { $0 ?? .nan }
            all.rodKW = inputs.rod
            all.solarKW = inputs.solar
            all.sun = inputs.sun
            all.outdoor = inputs.out
            all.outdoorDay = inputs.out24
            all.hour = inputs.hour
            all.isWeekend = inputs.weekend.map { $0 > 0 }
            all.house = inputs.house.indices.map { SIMD3(inputs.house[$0], inputs.house3[$0], inputs.house7[$0]) }
            return all
        }
    }

    private let model = HeatModel.shared
    private func load() throws -> Case {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "heat-model-test", withExtension: "json"))
        return try JSONDecoder().decode(Case.self, from: Data(contentsOf: file))
    }

    func testFindsTheBurnerLikeTheOriginal() throws {
        let test = try load(), all = model.chances(test.modelInputs, in: 0..<test.burner.count)
        for (index, chances) in all.enumerated() {
            XCTAssertEqual(chances.burner, test.burner[index], accuracy: 0.001, "\(index)")
            XCTAssertEqual(chances.heatingUp, test.heatingUp[index], accuracy: 0.001, "\(index)")
            XCTAssertEqual(chances.rodKW, test.rodKW[index], accuracy: 0.003, "\(index)")
        }
        // A part of it, for which only what lies near counts.
        let part = model.chances(test.modelInputs, in: 180..<220)
        XCTAssertEqual(part.count, 40)
        for (index, chances) in part.enumerated() { XCTAssertEqual(chances.burner, test.burner[180 + index], accuracy: 0.001) }
        XCTAssertEqual(model.chances(test.modelInputs, in: 5..<5), [])
    }

    func testFindsThePanelsLikeTheOriginal() throws {
        let test = try load(), inputs = test.inputs
        var sum = 0.0
        for index in test.panels.indices {
            sum = (index > 0 && test.day[index] == test.day[index - 1] ? sum : 0) + Double(inputs.solar[index]) / 4
            let around = [index - 1, index, index + 1].reduce(0.0) { $0 + (inputs.solar.indices.contains($1) ? Double(inputs.solar[$1]) : 0) } / 3
            let water = (max(0, index - 24)..<index).last { inputs.water[$0] != nil }.flatMap { inputs.water[$0] }
            let chance = model.panelsChance(solarKW: around, solarKWh: sum, sun: Double(inputs.sun[index]), outdoor: Double(inputs.out[index]), water: water.map(Double.init))
            XCTAssertEqual(chance, test.panels[index], accuracy: 0.001, "\(index)")
        }
    }

    func testEstimatesLitresAndDaysLikeTheOriginal() throws {
        let test = try load()
        let periods = test.periods.map { period in
            BurnerRate.Period(days: period.days, litres: period.litres ?? 0, burner: period.litres == nil ? nil : .init(hours: period.hours, cold: period.cold, heatingUp: period.heatingUp))
        }
        for (index, period) in test.periods.enumerated() {
            let rate = BurnerRate(Array(periods[..<index]))
            XCTAssertEqual(rate.litres(.init(hours: period.hours, cold: period.cold, heatingUp: period.heatingUp)), test.litres[index], accuracy: 0.001)
        }
        for (inputs, expected) in zip(test.days, test.burnerDays) { XCTAssertEqual(model.burnerDay.value(inputs), expected, accuracy: 0.001) }
        for (inputs, expected) in zip(test.rodInputs, test.rodDays) { XCTAssertEqual(model.rodDay.value(inputs), expected, accuracy: 0.001) }
    }

    private func flows(from first: LocalDay, days: Int, solar: Double, house: Double) -> FlowHistory {
        var amounts = EnergyAmounts()
        amounts.solar = solar
        amounts.houseFromSolar = solar / 4
        amounts.fedIn = solar * 3 / 4
        amounts.houseFromGrid = house - solar / 4
        return FlowHistory(totals: Dictionary(uniqueKeysWithValues: (0..<days).map { (first.adding($0), amounts) }))
    }

    private func weather(from first: LocalDay, days: Int, _ degrees: (Int) -> Float?) -> AirLevels {
        var series = AirSeries()
        series.merge((0..<days * 96).compactMap { slot in
            degrees(slot).map { value in
                var values = AirSample.noValues
                values[WeatherMetric.temperature.rawValue] = value
                return AirSample(time: first.start + Double(slot) * 900, values: values)
            }
        })
        return AirLevels(series)
    }

    private func water(from first: LocalDay, _ values: [Double?], rodWh: Double = 0) -> RodSeries {
        var series = RodSeries()
        let start = Int(first.start / 900)
        series.merge(Dictionary(uniqueKeysWithValues: values.enumerated().compactMap { index, value in value.map { (start + index, RodSample(wattHours: index % 96 == 60 ? rodWh : 0, waterC: $0)) } }))
        return series
    }

    func testSpreadsADaysSunAndKnowsTheClock() {
        // The clocks change on the second day.
        let first = day("2025-03-29"), series = water(from: first, Array(repeating: 40, count: 3 * 96 - 4))
        let conditions = HeatConditions(flows(from: first, days: 3, solar: 9760, house: 12_000), weather: weather(from: first, days: 3) { slot in
            (100..<104).contains(slot) ? nil : Float(slot)
        })
        let quarters = conditions.quarters(series)
        XCTAssertEqual(quarters.days.map(\.slots), [0..<96, 96..<188, 188..<284])
        XCTAssertEqual(quarters.inputs.solarKW[0..<96].reduce(0, +) / 4, 10, accuracy: 0.01)
        XCTAssertEqual(quarters.solarSoFar[187], 10, accuracy: 0.01)
        XCTAssertEqual(quarters.inputs.solarKW[10], 0)
        XCTAssertEqual(quarters.inputs.hour[95], 23.75)
        XCTAssertEqual(quarters.inputs.hour[104], 3)
        XCTAssertEqual(quarters.inputs.hour[188], 0)
        XCTAssertEqual(quarters.inputs.isWeekend[187], true)
        XCTAssertEqual(quarters.inputs.isWeekend[188], false)
        XCTAssertEqual(quarters.inputs.outdoor[102], 102, accuracy: 0.001)
        XCTAssertEqual(quarters.inputs.house[5], SIMD3(12, 12, 12))
        XCTAssertEqual(quarters.days[1].burnerInputs?.count, 10)
    }

    func testDaysWithoutReadingsFollowTheUsualBurner() {
        // The burner runs for four hours each night, and then nobody reads the water for five days.
        let first = day("2026-01-01"), night = (0..<16).map { min(58, 26 + 6 * Double($0)) }
        let parts: [[Double]] = [[20, 20], night, [45, 38, 32, 28, 25], Array(repeating: 22, count: 73)]
        let usual = parts.flatMap { $0 }.map { Double?.some($0) }, none = Array(repeating: Double?.none, count: 96)
        let values: [Double?] = Array((0..<50).map { (42..<47).contains($0) ? none : usual }.joined())
        let cold = weather(from: first, days: 50) { _ in 1 }, all = flows(from: first, days: 50, solar: 40_000, house: 30_000)
        let history = RodHistory(water(from: first, values, rodWh: 600), HeatConditions(all, weather: cold))
        func hours(_ number: Int) -> Double? { history.days[number].hours[.burner] }
        XCTAssertEqual(hours(10)!, 4, accuracy: 0.01)
        XCTAssertEqual(hours(44)!, 4, accuracy: 0.4)
        XCTAssertNil(history.days[44].waterC)
        // The rod's energy is known in the same way, but it never counts as measured.
        let bar = history.days[44]
        XCTAssertNil(bar.wattHours)
        XCTAssertEqual(bar.estimatedWattHours, 600, accuracy: 60)
        XCTAssertEqual(bar.estimatedRange.lowerBound, bar.estimatedWattHours - 300, accuracy: 0.01)
        XCTAssertEqual(history.days[10].wattHours, 600)
        XCTAssertEqual(history.days[10].estimatedWattHours, 0)
        XCTAssertEqual(history.sum(from: bar.start, to: bar.start + 6 * 3600).estimatedWattHours, 0, accuracy: 0.01)
        XCTAssertEqual(history.longestGap(from: first.start, to: first.adding(50).start), 5)
        XCTAssertEqual(history.coverage(from: first.start, to: first.adding(50).start), 1)
        XCTAssertEqual(history.readShare(from: first.start, to: first.adding(50).start), 0.9, accuracy: 0.001)
        // Without the sun and the weather of those days there is nothing to go by.
        let unknown = RodHistory(water(from: first, values))
        XCTAssertNil(unknown.days[44].hours[.burner])
        XCTAssertEqual(unknown.coverage(from: first.start, to: first.adding(50).start), 0.9, accuracy: 0.001)
    }
}
