import CoreGraphics
import Dispatch
import Foundation

public enum NotchFirstMousePolicy {
    public static func acceptsFirstClick(panelIsKey: Bool) -> Bool {
        _ = panelIsKey
        return true
    }
}

public enum HoverEvent: Sendable {
    case enteredTrigger
    case exitedTrigger
    case activatedTrigger
    case enteredCard
    case exitedCard
    case enteredComposer
    case exitedComposer
    case beganModalInteraction
    case endedModalInteraction
}

@MainActor
public final class HoverVisibilityMachine {
    public private(set) var isVisible = false
    public var onVisibilityChanged: (@MainActor (Bool) -> Void)?

    private let hideDelay: TimeInterval
    private let isPointerOverTrigger: @MainActor () -> Bool
    private var isPointerInsideTrigger = false
    private var suppressTriggerUntilExit = false
    private var isPointerInsideCard = false
    private var isModalInteractionActive = false
    private var isCardMenuTracking = false
    private var isCardHeldOpen = false
    private var showTask: Task<Void, Never>?
    private var pendingHideDeadline: DispatchTime?

    public init(
        hideDelay: TimeInterval = 0.4,
        isPointerOverTrigger: @escaping @MainActor () -> Bool = { true },
        onVisibilityChanged: (@MainActor (Bool) -> Void)? = nil
    ) {
        self.hideDelay = hideDelay
        self.isPointerOverTrigger = isPointerOverTrigger
        self.onVisibilityChanged = onVisibilityChanged
    }

    deinit {
        showTask?.cancel()
    }

    public func send(_ event: HoverEvent) {
        switch event {
        case .enteredTrigger:
            isPointerInsideTrigger = true
            guard !suppressTriggerUntilExit else { return }
            if isVisible {
                show()
            } else {
                scheduleShowIfNeeded()
            }
        case .activatedTrigger:
            isPointerInsideTrigger = true
            show()
        case .enteredCard:
            isPointerInsideCard = true
            show()
        // AppKit may focus a text field on presentation without user interaction.
        // Modal interactions suppress the card so system panels remain unobstructed.
        case .enteredComposer:
            break
        case .exitedTrigger:
            isPointerInsideTrigger = false
            suppressTriggerUntilExit = false
            cancelPendingShow()
            scheduleHideIfNeeded()
        case .exitedCard:
            isPointerInsideCard = false
            scheduleHideIfNeeded()
        case .exitedComposer:
            break
        case .beganModalInteraction:
            isModalInteractionActive = true
            isCardHeldOpen = false
            cancelPendingShow()
            pendingHideDeadline = nil
            setVisible(false)
        case .endedModalInteraction:
            isModalInteractionActive = false
            isPointerInsideTrigger = false
            isPointerInsideCard = false
        }
    }

    // Tracking areas can be rebuilt while the panel is visible, losing an exit event.
    // Only act on changes so repeated checks do not restart a pending hide delay.
    public func reconcilePointer(isInsideTrigger: Bool, isInsideCard: Bool) {
        guard isVisible else { return }
        guard isPointerInsideTrigger != isInsideTrigger || isPointerInsideCard != isInsideCard else { return }
        isPointerInsideTrigger = isInsideTrigger
        isPointerInsideCard = isInsideCard
        if isInsideTrigger || isInsideCard {
            show()
        } else {
            scheduleHideIfNeeded()
        }
    }

    public func reset() {
        cancelPendingShow()
        pendingHideDeadline = nil
        isPointerInsideTrigger = false
        suppressTriggerUntilExit = false
        isPointerInsideCard = false
        isModalInteractionActive = false
        isCardMenuTracking = false
        isCardHeldOpen = false
        setVisible(false)
    }

    public func setCardMenuTracking(_ isTracking: Bool) {
        isCardMenuTracking = isTracking
        if isTracking {
            pendingHideDeadline = nil
        } else {
            scheduleHideIfNeeded()
        }
    }

    public func setCardHeldOpen(_ heldOpen: Bool) {
        guard isCardHeldOpen != heldOpen else { return }
        isCardHeldOpen = heldOpen
        if heldOpen {
            pendingHideDeadline = nil
        } else {
            scheduleHideIfNeeded()
        }
    }

    public func dismiss(suppressingTriggerUntilExit: Bool = false) {
        let suppressTrigger = suppressingTriggerUntilExit && (isPointerInsideTrigger || suppressTriggerUntilExit)
        reset()
        suppressTriggerUntilExit = suppressTrigger
    }

    private func scheduleShowIfNeeded() {
        guard showTask == nil, !isModalInteractionActive else { return }
        showTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let self else { return }
            self.showTask = nil
            // AppKit can miss an exit when a tracking area moves or is rebuilt.
            guard self.isPointerOverTrigger() else {
                self.isPointerInsideTrigger = false
                return
            }
            self.show()
        }
    }

    private func cancelPendingShow() {
        showTask?.cancel()
        showTask = nil
    }

    private func show() {
        guard !isModalInteractionActive else { return }
        cancelPendingShow()
        pendingHideDeadline = nil
        setVisible(true)
    }

    private var canAutoHide: Bool {
        isVisible && !isPointerInsideTrigger && !isPointerInsideCard
            && !isModalInteractionActive && !isCardMenuTracking && !isCardHeldOpen
    }

    private func scheduleHideIfNeeded() {
        guard pendingHideDeadline == nil, canAutoHide else { return }
        // Start the delay at the exit event, even when the main actor is busy.
        // Re-entry clears this deadline and a later exit owns a new one.
        let deadline = DispatchTime.now() + max(0, hideDelay)
        pendingHideDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: deadline) { [weak self] in
            guard let self, self.pendingHideDeadline == deadline else { return }
            self.pendingHideDeadline = nil
            guard self.canAutoHide else { return }
            self.setVisible(false)
        }
    }

    private func setVisible(_ visible: Bool) {
        guard isVisible != visible else { return }
        isVisible = visible
        onVisibilityChanged?(visible)
    }
}

public enum NotchScreenSelector {
    public static func preferredScreenIndex(safeTopInsets: [CGFloat]) -> Int? {
        safeTopInsets.firstIndex { $0 > 0 }
    }
}

public enum NotchLayout {
    public static func triggerFrame(screenFrame: CGRect, safeTopInset: CGFloat) -> CGRect? {
        guard safeTopInset > 0 else { return nil }
        let height = max(30, safeTopInset)
        return CGRect(
            x: screenFrame.midX - 110,
            y: screenFrame.maxY - height,
            width: 220,
            height: height
        )
    }

    public static func cardFrame(screenFrame: CGRect, safeTopInset: CGFloat) -> CGRect? {
        cardFrame(screenFrame: screenFrame, safeTopInset: safeTopInset, cardHeight: 330)
    }

    public static func cardFrame(
        screenFrame: CGRect,
        safeTopInset: CGFloat,
        cardHeight: CGFloat
    ) -> CGRect? {
        guard cardHeight > 0, safeTopInset > 0 else { return nil }
        return CGRect(
            x: screenFrame.midX - NotchCardLayout.cardWidth / 2,
            y: screenFrame.maxY - cardHeight,
            width: NotchCardLayout.cardWidth,
            height: cardHeight
        )
    }

    public static func cardContentTopInset(
        screenFrame: CGRect,
        safeTopInset: CGFloat,
        auxiliaryTopLeftArea: CGRect?,
        auxiliaryTopRightArea: CGRect?,
        leadingSection: WorkspaceCardSection?,
        showsRefreshButton: Bool,
        reservesCalendarSyncTime: Bool = false
    ) -> CGFloat {
        guard let auxiliaryTopLeftArea, let auxiliaryTopRightArea, let leadingSection else {
            return safeTopInset
        }

        let titleWidth = NotchCardLayout.titleWidth(for: leadingSection, reservesCalendarSyncTime: reservesCalendarSyncTime)
        let actionsWidth = NotchCardLayout.headerActionsWidth(showsRefreshButton: showsRefreshButton)
        let headerHeightWithSpacing = NotchCardLayout.headerHeight + NotchCardLayout.cardSectionSpacing

        let contentHalfWidth = NotchCardLayout.cardWidth / 2 - NotchCardLayout.contentPadding
        let contentLeft = screenFrame.midX - contentHalfWidth
        let contentRight = screenFrame.midX + contentHalfWidth
        guard contentLeft >= auxiliaryTopLeftArea.minX,
              contentLeft + titleWidth <= auxiliaryTopLeftArea.maxX,
              contentRight - actionsWidth >= auxiliaryTopRightArea.minX,
              contentRight <= auxiliaryTopRightArea.maxX else {
            return safeTopInset
        }

        return max(0, safeTopInset - NotchCardLayout.contentPadding - headerHeightWithSpacing)
    }

    public static func collectionOverlayFrame(
        screenFrame: CGRect,
        safeTopInset: CGFloat,
        cardHeight: CGFloat
    ) -> CGRect? {
        cardFrame(
            screenFrame: screenFrame,
            safeTopInset: safeTopInset,
            cardHeight: cardHeight
        )
    }
}
