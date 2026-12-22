import SwiftUI

/// Audio levels and the meeting clock. They change many times a second, so they live apart from `Session`:
/// only the small views below redraw, not every window that shows meeting state.
@MainActor final class Meters: ObservableObject {
    @Published private(set) var levels = [Source: Double]()
    @Published private(set) var seconds = 0
    /// Half a point on the panel's 22-point meter. Finer changes are invisible.
    private static let steps = 44.0

    func set(_ level: Double, for source: Source) {
        let level = (level * Self.steps).rounded() / Self.steps
        if levels[source] != level { levels[source] = level }
    }

    func set(elapsed: Double) {
        let whole = Int(elapsed)
        if seconds != whole { seconds = whole }
    }

    func reset() {
        levels = [:]
        seconds = 0
    }
}

struct MeetingClock: View {
    @ObservedObject var meters: Meters
    var body: some View { Text(clockText(Double(meters.seconds))).monospacedDigit() }
}

struct LevelCapsule: View {
    @ObservedObject var meters: Meters
    let source: Source
    var body: some View {
        Capsule().fill(Color.primary.opacity(0.16)).frame(width: 22, height: 4).overlay(alignment: .leading) {
            Capsule().fill(Color.primary).frame(width: 22 * (meters.levels[source] ?? 0), height: 4)
        }
    }
}
