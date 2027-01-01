import Foundation

/// Finished days on disk: one file of log rows per day, and one file with everyone's totals.
struct DayStore {
    private struct Index: Codable {
        var version = Self.current
        var firstDay: LocalDay?
        var days: [EnergyDay] = []
        static let current = 1
    }

    private let directory: URL
    private(set) var days: [LocalDay: EnergyDay] = [:]
    /// The first day in the inverter's log, once it was found.
    var firstDay: LocalDay?

    /// Every hour of the days above, for the timeline.
    private(set) var hours = HourlySeries()

    /// Daily totals from before the inverter's log, from another source.
    private(set) var totals: [LocalDay: EnergyAmounts] = [:]

    private var totalsFile: URL { directory.appending(path: "totals.json") }
    private var hoursFile: URL { directory.appending(path: "hours-2.bin") }
    private var indexFile: URL { directory.appending(path: "days.json") }
    private func file(_ day: LocalDay) -> URL { directory.appending(path: "\(day).json") }

    init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: totalsFile) { totals = (try? Self.readTotals(data)) ?? [:] }
        guard let data = try? Data(contentsOf: indexFile), let index = try? JSONDecoder().decode(Index.self, from: data),
              index.version == Index.current else { return }
        firstDay = index.firstDay
        days = Dictionary(index.days.map { ($0.day, $0) }) { $1 }
        if let data = try? Data(contentsOf: hoursFile), let hours = HourlySeries(data: data) { self.hours = hours }
    }

    /// Days that were stored by an older version only have their rows. Takes about a second for a year.
    mutating func completeHours() throws {
        guard hours.slots.isEmpty, !days.isEmpty else { return }
        for day in days.keys.sorted() { hours.merge(FlowSum.bins(rows(of: day) ?? [], seconds: 3600)) }
        try hours.data.write(to: hoursFile, options: .atomic)
        // It knew nothing about the car.
        try? FileManager.default.removeItem(at: directory.appending(path: "hours-1.bin"))
    }

    private static func readTotals(_ data: Data) throws -> [LocalDay: EnergyAmounts] {
        let named = try JSONDecoder().decode([String: EnergyAmounts].self, from: data)
        return Dictionary(named.compactMap { name, amounts in LocalDay(name).map { ($0, amounts) } }) { $1 }
    }

    mutating func addTotals(_ data: Data) throws {
        totals.merge(try Self.readTotals(data)) { $1 }
        let named = Dictionary(uniqueKeysWithValues: totals.map { ($0.key.description, $0.value) })
        try JSONEncoder().encode(named).write(to: totalsFile, options: .atomic)
    }

    func rows(of day: LocalDay) -> [LogRow]? {
        guard days[day] != nil, let data = try? Data(contentsOf: file(day)) else { return nil }
        return (try? JSONDecoder().decode([[Double?]].self, from: data))?.compactMap(LogRow.init(packed:))
    }

    mutating func write(_ day: LocalDay, _ rows: [LogRow]) throws {
        // Otherwise the hours would start with this day, and the older ones would look complete.
        try completeHours()
        try JSONEncoder().encode(rows.map(\.packed)).write(to: file(day), options: .atomic)
        days[day] = EnergyDay(day: day, rows: rows)
        hours.merge(FlowSum.bins(rows, seconds: 3600))
    }

    func saveIndex() throws {
        // First, so that every day in the index has its hours.
        try hours.data.write(to: hoursFile, options: .atomic)
        let index = Index(firstDay: firstDay, days: days.values.sorted { $0.day < $1.day })
        try JSONEncoder().encode(index).write(to: indexFile, options: .atomic)
    }
}

/// The inverter's own log, copied to the phone day by day so that it can be browsed.
public actor EnergyHistory {
    public typealias Fetch = @Sendable (_ first: LocalDay, _ last: LocalDay) async throws -> [LogRow]

    // A week takes the inverter about 20 seconds, which is how long a tapped day may wait behind it.
    private static let chunkDays = 7

    private var store: DayStore
    private let fetch: Fetch
    private let now: @Sendable () -> Date
    private let downloads = OneAtATime()
    private var today: EnergyDay?
    private var todaysHours: [Int: FlowSum] = [:]
    private var batteryLog = BatteryLog()

    public init(directory: URL, now: @escaping @Sendable () -> Date = { .now }, fetch: @escaping Fetch) throws {
        store = try DayStore(directory: directory)
        self.now = now
        self.fetch = fetch
    }

    public var days: [LocalDay: EnergyDay] {
        var days = store.days
        let logStart = store.days.values.filter { $0.coverage > 0 }.map(\.day).min()
        for (day, total) in store.totals where logStart.map({ day < $0 }) ?? true { days[day] = EnergyDay(day: day, total: total) }
        if let today, today.day == LocalDay(now()) { days[today.day] = today }
        return days
    }

    /// Days that won't change any more.
    public var finishedDays: [EnergyDay] { days.values.filter { $0.coverage > 0 && $0.day != today?.day } }

    /// The stored days and today, ready for the timeline.
    public func timeline(rod: RodHistory = RodHistory()) throws -> FlowHistory {
        try store.completeHours()
        var hours = store.hours
        if let today, today.day == LocalDay(now()) { hours.merge(todaysHours) }
        return FlowHistory(hours: hours, totals: store.totals, rod: rod)
    }

    /// Every time the battery went from full to empty, oldest first. The first call reads all stored days.
    public func discharges() async -> [BatteryDischarge] {
        let known = store.days.keys.sorted()
        var log = batteryLog
        if log.days != Array(known.prefix(log.days.count)) { log = BatteryLog() }
        for (index, day) in known.dropFirst(log.days.count).enumerated() {
            log.add(day, store.rows(of: day) ?? [])
            // Lets a tapped day or today's values pass.
            if index % 10 == 9 { await Task.yield() }
        }
        if log.days.count > batteryLog.days.count || batteryLog.days.isEmpty { batteryLog = log }
        return log.discharges
    }

    /// Without a download, so that it can run while the timeline moves.
    public func storedRows(of day: LocalDay) -> [LogRow]? { store.rows(of: day) }

    /// Nil until the start of the log was reached.
    public var firstDay: LocalDay? { store.totals.keys.min() ?? store.firstDay }

    public func importTotals(from file: URL) throws { try store.addTotals(Data(contentsOf: file)) }

    public func rows(of day: LocalDay) async throws -> [LogRow] {
        if let rows = store.rows(of: day) { return rows }
        let isFinished = day <= lastFinishedDay
        let last = min(day.adding(1), LocalDay(now()))
        let rows = InverterLog.byDay(try await download(day, last))[day] ?? []
        if isFinished {
            if !rows.isEmpty {
                try store.write(day, rows)
                try store.saveIndex()
            }
        } else if day == LocalDay(now()) {
            today = EnergyDay(day: day, rows: rows)
            todaysHours = FlowSum.bins(rows, seconds: 3600)
        }
        return rows
    }

    /// Downloads the newest missing week. Returns false when nothing is missing.
    public func loadMore() async throws -> Bool {
        var newest = lastFinishedDay
        while store.days[newest] != nil { newest = newest.adding(-1) }
        if let first = store.firstDay, newest < first { return false }

        var oldest = newest
        while oldest.days(until: newest) + 1 < Self.chunkDays, store.days[oldest.adding(-1)] == nil,
              store.firstDay.map({ oldest > $0 }) ?? true {
            oldest = oldest.adding(-1)
        }
        // One extra day, because a day's last row is logged just after midnight.
        let byDay = InverterLog.byDay(try await download(oldest, newest.adding(1)))
        let wanted = Array(sequence(first: oldest) { $0 < newest ? $0.adding(1) : nil })
        let isEmpty = wanted.allSatisfy { byDay[$0] == nil }
        let withData = store.days.values.filter { $0.coverage > 0 }.map(\.day)
        // An empty log at the very beginning is a fault, not the start of the history.
        if isEmpty && withData.isEmpty { throw DeviceError.unexpectedResponse }

        for day in wanted { try store.write(day, byDay[day] ?? []) }
        if store.firstDay == nil, let first = store.days.values.filter({ $0.coverage > 0 }).map(\.day).min(),
           oldest.days(until: first) >= 2 * Self.chunkDays {
            store.firstDay = first
        }
        try store.saveIndex()
        return true
    }

    /// Takes over days that the web version already downloaded: day → packed rows.
    public func importDays(from file: URL) throws {
        let packed = try JSONDecoder().decode([String: [[Double?]]].self, from: Data(contentsOf: file))
        for (name, rows) in packed {
            guard let day = LocalDay(name), store.days[day] == nil, day <= lastFinishedDay else { continue }
            try store.write(day, rows.compactMap(LogRow.init(packed:)))
        }
        try store.saveIndex()
    }

    private func download(_ first: LocalDay, _ last: LocalDay) async throws -> [LogRow] {
        let fetch = fetch
        return try await downloads.run { try await fetch(first, last) }
    }

    /// Yesterday's last row is logged at about midnight, so yesterday counts from a quarter past.
    private var lastFinishedDay: LocalDay { LocalDay(now().addingTimeInterval(-15 * 60)).adding(-1) }
}
