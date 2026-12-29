import Foundation

/// One monitor's past values, copied to the phone week by week so that they can be browsed.
public actor AirHistory {
    private struct Progress: Codable {
        /// Everything between these two was asked for.
        var from: Double
        var to: Double
        var emptyWeeks = 0
    }

    // A monitor may have been unplugged for a while. The cloud keeps only a month or two, so looking further back is a waste.
    private static let mostEmptyWeeks = 4
    // The hundred requests a day are shared with the nightly backup.
    private static let newestAfter = 1800.0

    private let directory: URL
    private let monitorName: String
    private let now: @Sendable () -> Date
    private let send: HTTPSend
    private var series: AirSeries
    private var progress: Progress?
    private var monitor: AwairCloud.Monitor?
    private var monitorToken = ""
    public private(set) var levels: AirLevels

    private var seriesFile: URL { directory.appending(path: "quarters-1.bin") }
    private var progressFile: URL { directory.appending(path: "progress.json") }

    /// - Parameter monitor: its name as the monitor itself reports it. An account can have several.
    public init(directory: URL, monitor: String, now: @escaping @Sendable () -> Date = { .now }, send: @escaping HTTPSend = HTTP.live) throws {
        let directory = directory.appending(path: monitor)
        monitorName = monitor
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        self.now = now
        self.send = send
        let saved = (try? Data(contentsOf: directory.appending(path: "quarters-1.bin"))).flatMap(AirSeries.init(data:))
        series = saved ?? AirSeries()
        levels = AirLevels(series)
        // Without the values, what was asked for says nothing.
        if saved != nil, let data = try? Data(contentsOf: directory.appending(path: "progress.json")) {
            progress = try? JSONDecoder().decode(Progress.self, from: data)
        }
    }

    /// Loads one more week: new values first, then older ones. Returns false when nothing is missing.
    public func loadMore(token: String) async throws -> Bool {
        let now = now().timeIntervalSince1970
        let step = Double(AirSeries.step)
        // The quarter that is still running is asked for again once it is over.
        let quarter = (now / step).rounded(.down) * step
        var next = progress ?? Progress(from: quarter, to: quarter)
        let from: Double, to: Double
        let isNew = quarter - next.to >= Self.newestAfter
        if isNew {
            from = next.to
            to = min(quarter, from + AwairCloud.longest)
        } else if next.emptyWeeks < Self.mostEmptyWeeks {
            to = next.from
            from = to - AwairCloud.longest
        } else {
            return false
        }

        let cloud = AwairCloud(token: token, send: send)
        let monitor = try await findMonitor(cloud, token)
        let samples: [AirSample]
        do {
            samples = try await cloud.averages(of: monitor, from: from, to: to)
        } catch AwairCloudError.unexpected(let status) where !isNew && (400..<500).contains(status) {
            // Awair keeps its values only for a while. Asking for older ones may be refused instead of answered with nothing.
            samples = []
        }
        if isNew {
            next.to = to
        } else {
            next.from = from
            next.emptyWeeks = samples.isEmpty ? next.emptyWeeks + 1 : 0
        }
        series.merge(samples)
        // The values first, so that the progress never promises more than there is.
        try series.data.write(to: seriesFile, options: .atomic)
        try JSONEncoder().encode(next).write(to: progressFile, options: .atomic)
        progress = next
        levels = AirLevels(series)
        return true
    }

    private func findMonitor(_ cloud: AwairCloud, _ token: String) async throws -> AwairCloud.Monitor {
        if let monitor, monitorToken == token { return monitor }
        guard let found = try await cloud.monitors().first(where: { $0.id == monitorName }) else { throw AwairCloudError.noMonitor }
        monitor = found
        monitorToken = token
        return found
    }
}
