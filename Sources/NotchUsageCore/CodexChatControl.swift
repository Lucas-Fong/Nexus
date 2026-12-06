import Foundation

public final class CodexChatControl: @unchecked Sendable {
    enum WatchdogAction {
        case none, interrupt(threadID: String, turnID: String), terminate
    }

    private let lock = NSLock()
    private let inactivityLimit: TimeInterval
    private var lastActivity = ProcessInfo.processInfo.systemUptime
    private var ids: (thread: String, turn: String)?
    private var stopAt: TimeInterval?
    private var sentInterrupt = false
    private var timedOut = false

    public init(inactivityLimit: TimeInterval = 180) {
        self.inactivityLimit = inactivityLimit
    }

    public func stop() {
        lock.withLock {
            if stopAt == nil { stopAt = ProcessInfo.processInfo.systemUptime }
        }
    }

    func accepted(threadID: String, turnID: String?) {
        lock.withLock {
            ids = turnID.map { (threadID, $0) }
            lastActivity = ProcessInfo.processInfo.systemUptime
        }
    }

    func markActivity() {
        lock.withLock { lastActivity = ProcessInfo.processInfo.systemUptime }
    }

    func poll() -> WatchdogAction {
        lock.withLock {
            let now = ProcessInfo.processInfo.systemUptime
            if let stopAt {
                if now - stopAt >= 8 { return .terminate }
                if let ids, !sentInterrupt {
                    sentInterrupt = true
                    return .interrupt(threadID: ids.thread, turnID: ids.turn)
                }
                return .none
            }
            if ids != nil && now - lastActivity >= inactivityLimit {
                timedOut = true
                return .terminate
            }
            return .none
        }
    }

    var shutdownError: CodexChatError? {
        lock.withLock {
            if timedOut { return .timedOut }
            return stopAt == nil ? nil : .interrupted
        }
    }
}
