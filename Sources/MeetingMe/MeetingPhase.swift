/// Where a meeting or an audio test is between starting and being saved. Modelled in `specs/tla/MeetingLifecycle.tla`.
enum MeetingPhase: Equatable, Sendable {
    enum Kind: Sendable { case meeting, test }
    case idle
    /// Asking for the microphone and creating the meeting. Can still be refused.
    case preparing
    /// Audio devices are connecting.
    case opening(Kind)
    case running(Kind)
    /// Devices are closed. The last words are still being transcribed.
    case closing(Kind)

    var kind: Kind? {
        switch self {
        case .idle, .preparing: nil
        case .opening(let kind), .running(let kind), .closing(let kind): kind
        }
    }

    /// Neither idle nor settled: starting or stopping again must wait.
    var isChanging: Bool {
        switch self {
        case .idle, .running: false
        case .preparing, .opening, .closing: true
        }
    }

    func canMove(to next: MeetingPhase) -> Bool {
        switch (self, next) {
        case (.idle, .preparing), (.preparing, .idle), (.preparing, .opening), (.closing, .idle): true
        case (.opening(let old), .running(let new)), (.opening(let old), .closing(let new)),
            (.running(let old), .closing(let new)):
            old == new
        default: false
        }
    }
}
