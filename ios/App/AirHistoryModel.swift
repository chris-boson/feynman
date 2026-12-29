import FeynmanCore
import Foundation
import Observation

/// One air value over time, from the values that were loaded from Awair's cloud.
@MainActor @Observable
final class AirHistoryModel: TimelineContent {
    var metric = AirMetric.co2
    private(set) var levels = AirLevels()
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var hasToken = false
    /// Counts up whenever there is something new to draw.
    private(set) var revision = 0

    @ObservationIgnored private var history: (monitor: String, values: AirHistory)?
    @ObservationIgnored private let send: HTTPSend
    @ObservationIgnored private let isSimulated: Bool

    init() {
        #if DEBUG
        let send = DebugLaunch.awairCloud ?? HTTP.live
        isSimulated = DebugLaunch.awairCloud != nil
        #else
        let send = HTTP.live
        isSimulated = false
        #endif
        self.send = send
        hasToken = isSimulated || !SharedStore.shared.airToken.isEmpty
    }

    var available: ClosedRange<LocalDay> {
        let today = LocalDay(.now)
        return min(levels.first.map { LocalDay(seconds: $0) } ?? today, today)...today
    }

    func prepare(_ viewport: Viewport) {}

    func scale(_ viewport: Viewport) -> TimelineScale {
        let known = levels.points(metric, in: viewport).filter { $0.mean != nil }
        let scale = metric.scale(known.map(\.low).min() ?? 0, known.map(\.high).max() ?? 0)
        return TimelineScale(unit: "\(metric)", range: scale.range)
    }

    func place(at time: Double, in viewport: Viewport) -> Double? { point(at: time, in: viewport)?.time }

    func point(at time: Double, in viewport: Viewport) -> AirPoint? {
        levels.points(metric, in: viewport).min { abs($0.time - time) < abs($1.time - time) }
    }

    /// Copies the past values week by week, new ones first, until its task is cancelled.
    func run() async {
        while !Task.isCancelled {
            let token = SharedStore.shared.airToken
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
                error = nil
                isLoading = more
                // A hundred requests a day have to last, also when the app stays open.
                if !more { pause = .seconds(20 * 60) }
            } catch {
                isLoading = false
                if !Task.isCancelled { self.error = error.localizedDescription }
                pause = .seconds(error as? AwairCloudError == .unreachable ? 60 : 3600)
            }
            await refresh(history)
            try? await Task.sleep(for: pause)
        }
    }

    /// The values of the monitor in this home.
    private func open() -> AirHistory? {
        let monitor = isSimulated ? "awair-element_1" : SharedStore.shared.airMonitor
        guard !monitor.isEmpty else { return nil }
        if let history, history.monitor == monitor { return history.values }
        let values = try? AirHistory(directory: .applicationSupportDirectory.appending(path: "air-values"), monitor: monitor, send: send)
        history = values.map { (monitor, $0) }
        levels = AirLevels()
        return values
    }

    private func refresh(_ history: AirHistory) async {
        let levels = await history.levels
        guard levels.first != self.levels.first || levels.end != self.levels.end else { return }
        self.levels = levels
        revision += 1
    }
}
