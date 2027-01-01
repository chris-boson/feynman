import FeynmanCore
import Foundation
import Observation
import SwiftUI

/// The stretch of time that the timelines of all tabs keep in common while it is locked.
@MainActor @Observable
final class SharedFrame {
    private static let key = "keepsPeriodAcrossTabs", periodKey = "keptPeriod"

    private(set) var isLocked = UserDefaults.standard.bool(forKey: SharedFrame.key)
    private(set) var viewport: Viewport?
    private(set) var span: StatisticsSpan?

    init() {
        // Start, end, and the span's place among all spans.
        guard isLocked, let kept = UserDefaults.standard.array(forKey: Self.periodKey) as? [Double], kept.count >= 2, kept[1] > kept[0] else { return }
        viewport = Viewport(start: kept[0], end: kept[1])
        let spans = StatisticsSpan.allCases
        span = kept.count > 2 && spans.indices.contains(Int(kept[2])) ? spans[Int(kept[2])] : nil
    }

    func lock(to model: TimelineModel) {
        isLocked = true
        UserDefaults.standard.set(true, forKey: Self.key)
        keep(model)
    }

    func unlock() {
        isLocked = false
        viewport = nil
        UserDefaults.standard.set(false, forKey: Self.key)
        UserDefaults.standard.removeObject(forKey: Self.periodKey)
    }

    func keep(_ model: TimelineModel) {
        guard isLocked else { return }
        viewport = model.settled
        span = model.span
        store(model.settled, model.span)
    }

    private func store(_ viewport: Viewport, _ span: StatisticsSpan?) {
        // Someone who locked today wants to see the new day tomorrow.
        guard viewport != Viewport(LocalDay(.now)...LocalDay(.now)) else { return UserDefaults.standard.removeObject(forKey: Self.periodKey) }
        let place = span.flatMap { StatisticsSpan.allCases.firstIndex(of: $0) }.map { [Double($0)] } ?? []
        UserDefaults.standard.set([viewport.start, viewport.end] + place, forKey: Self.periodKey)
    }

    /// Without a kept period, the first timeline after the app's start sets it for the others.
    func apply(to model: TimelineModel) {
        guard isLocked else { return }
        if let viewport { model.follow(viewport, span) } else { keep(model) }
    }
}

/// The headline of a timeline, with the way back to today and the lock.
struct TimelineHeader: View {
    let title: String
    let model: TimelineModel
    var hasControls = true
    @Environment(SharedFrame.self) private var frame: SharedFrame?

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.title2.bold())
            Spacer()
            if hasControls {
                Button("Today") { model.show(.day, around: LocalDay(.now)) }
                    .disabled(model.settled == Viewport(LocalDay(.now)...LocalDay(.now)))
                if let frame { lock(frame) }
            }
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
    }

    private func lock(_ frame: SharedFrame) -> some View {
        Button { frame.isLocked ? frame.unlock() : frame.lock(to: model) } label: {
            Label(frame.isLocked ? "Locked" : "Lock", systemImage: frame.isLocked ? "lock.fill" : "lock.open")
        }
        .tint(frame.isLocked ? Color.accentColor : Color.secondary)
        .accessibilityLabel("Same period in all tabs")
        .accessibilityValue(frame.isLocked ? "On" : "Off")
        .sensoryFeedback(.selection, trigger: frame.isLocked)
        .onChange(of: model.arrivals) { frame.keep(model) }
        // Another tab may have moved on while this one was out of sight.
        .onChange(of: frame.viewport, initial: true) { frame.apply(to: model) }
        .onAppear { frame.apply(to: model) }
    }
}
