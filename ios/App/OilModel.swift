import FeynmanCore
import Foundation
import Observation

/// The owner's oil log and what follows from it.
@MainActor @Observable
final class OilModel {
    private(set) var log = OilLog()
    private(set) var history = OilHistory()
    private(set) var error: String?
    /// Counts up whenever there is something new to draw.
    private(set) var revision = 0

    @ObservationIgnored private let file = OilFile(.applicationSupportDirectory.appending(path: "oil.json"))
    /// Without this, an unreadable log would be replaced by an empty one.
    @ObservationIgnored private var canSave = false

    init() {
        #if DEBUG
        if let log = DebugLaunch.oilLog {
            show(log)
            return
        }
        #endif
        do {
            if let log = try file.load() {
                show(log)
            } else if let bundled = Bundle.main.url(forResource: "oil", withExtension: "json"), let log = try OilFile(bundled).load() {
                try file.save(log)
                show(log)
            }
            canSave = true
        } catch {
            self.error = "The oil readings on this iPhone can't be read, so nothing can be changed. \(error.localizedDescription)"
        }
    }

    /// Returns false if it couldn't be stored; then nothing has changed.
    func save(_ entry: OilEntry) -> Bool { change { $0.save(entry) } }
    func delete(_ id: String) -> Bool { change { $0.delete(id) } }

    private func change(_ edit: (inout OilLog) -> Void) -> Bool {
        guard canSave else { return false }
        var new = log
        edit(&new)
        do {
            try file.save(new)
            show(new)
            error = nil
            return true
        } catch {
            self.error = "The change couldn't be stored. \(error.localizedDescription)"
            return false
        }
    }

    private func show(_ log: OilLog) {
        self.log = log
        history = OilHistory(log.entries)
        revision += 1
    }
}

/// Oil per day, week or month.
@MainActor
final class OilTimeline: TimelineContent {
    let oil: OilModel

    init(_ oil: OilModel) { self.oil = oil }

    var available: ClosedRange<LocalDay> {
        let today = LocalDay(.now)
        return min(oil.history.first ?? today, today)...today
    }

    func prepare(_ viewport: Viewport) {}

    func scale(_ viewport: Viewport) -> TimelineScale {
        let detail = Self.detail(viewport)
        let highest = oil.history.bars(detail, in: viewport).map(\.litres).max() ?? 0
        return TimelineScale(unit: "\(detail)", range: 0...ChartScale.fitting(max(highest, 1)).top)
    }

    func place(at time: Double, in viewport: Viewport) -> Double? { bar(at: time, in: viewport).map { ($0.start + $0.end) / 2 } }

    func bar(at time: Double, in viewport: Viewport) -> OilBar? {
        oil.history.bars(Self.detail(viewport), in: viewport).first { ($0.start..<$0.end).contains(time) }
    }

    /// Readings are days apart, so there is nothing below a day.
    static func detail(_ viewport: Viewport) -> Detail {
        let detail = Detail(span: viewport.span)
        return detail.isPower ? .days : detail
    }
}
