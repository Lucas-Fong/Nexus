public struct NaviDesktopReplyWait {
    public enum State: Equatable {
        case waiting, waitingLonger, finished, timedOut
    }

    private static let idleLimit: Duration = .seconds(180)
    private var lastSeenGenerating: Duration = .zero

    public init() {}

    public mutating func observe(_ snapshot: NaviDesktopTranscript?, elapsed: Duration) -> State {
        if let snapshot {
            if snapshot.isGenerating {
                // Navi can keep the same research status for several minutes.
                lastSeenGenerating = elapsed
            } else if let reply = snapshot.turns.last?.reply, !reply.isEmpty {
                return .finished
            }
        }

        if elapsed - lastSeenGenerating > Self.idleLimit { return .timedOut }
        return elapsed > Self.idleLimit ? .waitingLonger : .waiting
    }
}
