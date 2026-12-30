import FeynmanCore
import Foundation
import Observation

/// The air values over time, from the values that were loaded from Awair's cloud.
@MainActor @Observable
final class AirHistoryModel: TimelineContent {
    /// Never empty.
    private(set) var metrics = [AirMetric.temperature]
    private(set) var levels = AirLevels()
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var hasToken = false
    /// Counts up whenever there is something new to draw.
    private(set) var revision = 0

    /// All monitors in the Awair account.
    private(set) var monitors: [AwairCloud.Monitor]
    /// The one that is shown.
    private(set) var monitor: String
    /// The current values of a monitor that can't be read in this network.
    private(set) var remote: Reading<AirReading>?
    private(set) var remoteError: String?

    @ObservationIgnored private let store = SharedStore.shared
    @ObservationIgnored private var history: (monitor: String, values: AirHistory)?
    @ObservationIgnored private let send: HTTPSend
    @ObservationIgnored private let isSimulated: Bool

    init() {
        #if DEBUG
        let simulated = DebugLaunch.awairCloud
        #else
        let simulated: HTTPSend? = nil
        #endif
        send = simulated ?? HTTP.live
        isSimulated = simulated != nil
        monitors = SharedStore.shared.airMonitors
        monitor = ""
        hasToken = isSimulated || !store.airToken.isEmpty
        monitor = store.airChoice.isEmpty ? home : store.airChoice
    }

    /// The monitor that the app reads directly.
    private var home: String { isSimulated ? "awair-element_1" : store.airMonitor }
    var isHome: Bool { monitor.isEmpty || monitor == home }

    var available: ClosedRange<LocalDay> {
        let today = LocalDay(.now)
        return min(levels.first.map { LocalDay(seconds: $0) } ?? today, today)...today
    }

    func prepare(_ viewport: Viewport) {}

    func scale(_ viewport: Viewport) -> TimelineScale {
        TimelineScale(unit: "\(metrics)", ranges: metrics.map { metric in
            let known = levels.points(metric, in: viewport).filter { $0.mean != nil }
            return metric.scale(known.map(\.low).min() ?? 0, known.map(\.high).max() ?? 0)
        })
    }

    /// All of them are measured at the same times.
    func place(at time: Double, in viewport: Viewport) -> Double? { point(metrics[0], at: time, in: viewport)?.time }

    func show(only metric: AirMetric) { metrics = [metric] }

    func show(_ metric: AirMetric, _ isShown: Bool) {
        let chosen = AirMetric.allCases.filter { $0 == metric ? isShown : metrics.contains($0) }
        if !chosen.isEmpty { metrics = chosen }
    }

    func point(_ metric: AirMetric, at time: Double, in viewport: Viewport) -> AirPoint? {
        levels.points(metric, in: viewport).min { abs($0.time - time) < abs($1.time - time) }
    }

    /// Shows another monitor. The tasks below have to start again for it.
    func choose(_ id: String) {
        guard id != monitor else { return }
        // So that a new monitor at home is followed as long as nothing else was chosen.
        store.airChoice = id == home ? "" : id
        monitor = id
        forget()
    }

    private func forget() {
        history = nil
        levels = AirLevels()
        remote = nil
        remoteError = nil
        error = nil
        revision += 1
    }

    /// Copies the past values week by week, new ones first, until its task is cancelled.
    func run() async {
        await findMonitors()
        while !Task.isCancelled {
            let token = store.airToken
            hasToken = isSimulated || !token.isEmpty
            guard hasToken else { return }
            guard let history = open() else {
                error = "Open this tab once on your home Wi-Fi, so that the app knows which Awair it is."
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            await refresh(history)
            var pause = Duration.seconds(1)
            do {
                isLoading = true
                let more = try await history.loadMore(token: token)
                guard !Task.isCancelled else { return }
                error = nil
                isLoading = more
                // A hundred requests a day have to last, also when the app stays open.
                if !more { pause = .seconds(30 * 60) }
            } catch {
                guard !Task.isCancelled else { return }
                isLoading = false
                self.error = error.localizedDescription
                pause = .seconds(error as? AwairCloudError == .unreachable ? 60 : 3600)
            }
            await refresh(history)
            try? await Task.sleep(for: pause)
        }
    }

    /// Reads the current values of a monitor elsewhere until its task is cancelled.
    func followRemote() async {
        while !Task.isCancelled, !isHome {
            if let shown = monitors.first(where: { $0.id == monitor }) {
                do {
                    let latest = try await AwairCloud(token: store.airToken, send: send).latest(of: shown)
                    guard !Task.isCancelled else { return }
                    remote = latest ?? remote
                    let isOld = latest.map { $0.at.timeIntervalSinceNow < -1800 } ?? true
                    remoteError = isOld ? "This Awair seems to be offline." : nil
                } catch {
                    guard !Task.isCancelled else { return }
                    remoteError = error.localizedDescription
                }
            }
            // Three hundred requests a day are allowed.
            try? await Task.sleep(for: .seconds(shownIsKnown ? 300 : 2))
        }
    }

    private var shownIsKnown: Bool { monitors.contains { $0.id == monitor } }

    private func findMonitors() async {
        guard isSimulated || !store.airToken.isEmpty else { return }
        guard let found = try? await AwairCloud(token: store.airToken, send: send).monitors(), found != monitors else { return }
        monitors = found
        store.airMonitors = found
    }

    private func open() -> AirHistory? {
        // The monitor at home is only known once it has answered, and it can be replaced.
        if store.airChoice.isEmpty, monitor != home {
            monitor = home
            forget()
        }
        guard !monitor.isEmpty else { return nil }
        if let history, history.monitor == monitor { return history.values }
        let values = try? AirHistory(directory: .applicationSupportDirectory.appending(path: "air-values"), monitor: monitor, send: send)
        history = values.map { (monitor, $0) }
        return values
    }

    private func refresh(_ history: AirHistory) async {
        let levels = await history.levels
        guard !Task.isCancelled, levels.first != self.levels.first || levels.end != self.levels.end else { return }
        self.levels = levels
        revision += 1
    }
}
