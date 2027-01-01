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

/// Shows the same period in every tab.
struct TimelineLock: View {
    let model: TimelineModel
    @Environment(SharedFrame.self) private var frame: SharedFrame?

    var body: some View {
        if let frame { button(frame) }
    }

    private func button(_ frame: SharedFrame) -> some View {
        Button { frame.isLocked ? frame.unlock() : frame.lock(to: model) } label: {
            Image(systemName: frame.isLocked ? "lock.fill" : "lock.open").frame(width: 24, height: 20)
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
        .tint(frame.isLocked ? Color.accentColor : Color.secondary)
        .accessibilityLabel("Same period in all tabs")
        .accessibilityValue(frame.isLocked ? "On" : "Off")
        .sensoryFeedback(.selection, trigger: frame.isLocked)
        // Another tab may have moved on while this one was out of sight.
        .onChange(of: frame.viewport, initial: true) { frame.apply(to: model) }
        .onAppear {
            model.arrived = { [weak model] in if let model { frame.keep(model) } }
            frame.apply(to: model)
        }
    }
}
