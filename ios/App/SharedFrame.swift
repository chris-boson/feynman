import FeynmanCore
import Foundation
import Observation
import SwiftUI

/// The stretch of time that the timelines of all tabs keep in common while it is locked.
@MainActor @Observable
final class SharedFrame {
    private static let key = "keepsPeriodAcrossTabs"

    private(set) var isLocked = UserDefaults.standard.bool(forKey: SharedFrame.key)
    private(set) var viewport: Viewport?
    private(set) var span: StatisticsSpan?

    func lock(to model: TimelineModel) {
        isLocked = true
        UserDefaults.standard.set(true, forKey: Self.key)
        keep(model)
    }

    func unlock() {
        isLocked = false
        viewport = nil
        UserDefaults.standard.set(false, forKey: Self.key)
    }

    func keep(_ model: TimelineModel) {
        guard isLocked else { return }
        viewport = model.settled
        span = model.span
    }

    /// The first timeline after the app's start sets the period for the others.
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
