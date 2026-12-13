import Foundation
import IOKit.pwr_mgt

@MainActor
public final class ScreenAwakeSession {
    public private(set) var expiresAt: Date?
    public var onChange: (() -> Void)?

    private let duration: TimeInterval
    private let releaseAssertion: (IOPMAssertionID) -> IOReturn
    private var assertionID: IOPMAssertionID?
    private var expirationTask: Task<Void, Never>?

    public init(
        duration: TimeInterval = 3600,
        releaseAssertion: @escaping (IOPMAssertionID) -> IOReturn = { IOPMAssertionRelease($0) }
    ) {
        self.duration = duration
        self.releaseAssertion = releaseAssertion
    }

    deinit {
        expirationTask?.cancel()
        if let assertionID {
            IOPMAssertionRelease(assertionID)
        }
    }

    @discardableResult
    public func toggle() -> Bool {
        if assertionID != nil {
            return stop()
        }

        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithDescription(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            "Nexus 暂缓锁屏" as CFString,
            nil,
            nil,
            nil,
            duration,
            kIOPMAssertionTimeoutActionRelease as CFString,
            &id
        )
        guard result == kIOReturnSuccess else { return false }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(duration))
        assertionID = id
        expiresAt = Date().addingTimeInterval(duration)
        expirationTask = Task { [weak self] in
            try? await clock.sleep(until: deadline)
            guard !Task.isCancelled else { return }
            self?.stop(atDeadline: true)
        }
        onChange?()
        return true
    }

    @discardableResult
    public func stop() -> Bool {
        stop(atDeadline: false)
    }

    @discardableResult
    private func stop(atDeadline: Bool) -> Bool {
        guard let assertionID else { return true }

        let result = releaseAssertion(assertionID)
        // powerd returns BadArgument for an assertion it has already removed.
        // At the deadline its own timeout also releases the assertion.
        guard result == kIOReturnSuccess || result == kIOReturnBadArgument || atDeadline else {
            return false
        }
        self.assertionID = nil
        expirationTask?.cancel()
        expirationTask = nil
        expiresAt = nil
        onChange?()
        return true
    }
}
