import AppKit
import NotchUsageCore

@MainActor
final class NotchOverlayController: NSObject {
    private lazy var visibility = HoverVisibilityMachine(isPointerOverTrigger: { [weak self] in
        self?.triggerPanel?.frame.contains(NSEvent.mouseLocation) == true
    })
    private let onExpanded: @MainActor () -> Void
    private let onDropSourceText: @MainActor (String) -> Void
    private let onDropTaskContent: @MainActor (IncomingContent) -> Void
    private let onCollectionStatusChanged: @MainActor (CollectionDropState) -> Void
    private let onTaskStatusChanged: @MainActor (CollectionDropState) -> Void
    private let collectionDropMachine: CollectionDropMachine
    private var triggerPanel: NSPanel?
    private var cardPanel: NSPanel?
    private var trackedCardMenu: ObjectIdentifier?
    private var cardContentView: NSView?
    private var collectionDropOverlay: CollectionDropOverlayView?
    private var pointerReconciliationTask: Task<Void, Never>?
    private var dropDismissTask: Task<Void, Never>?
    private var taskStatusDismissTask: Task<Void, Never>?
    private var collectionDragExitTask: Task<Void, Never>?
    private var preferences = PopupWorkspacePreferences.default
    private var cardHeight: CGFloat = 330
    private var pendingCardHeight: CGFloat?
    private var transcriptSource: WorkspaceTranscriptSource?
    private var isFloatingBall = false
    private var isDraggingFloatingBall = false
    private var suppressFloatingHoverUntilExit = false
    private var workspaceAppearance: WorkspaceAppearance = .system
    var onSelectTranscript: (() -> Bool)?
    var onCardContentTopInsetChanged: ((CGFloat) -> Void)?
    var onTranscriptPlacementChanged: ((Int, CGFloat) -> Void)?
    var onFloatingBallPositionChanged: ((FloatingBallPosition, String?) -> Void)?
    var onOpenConfiguration: (() -> Void)?
    var onDismissed: (() -> Void)?

    func positionTranscript(_ source: WorkspaceTranscriptSource?) {
        transcriptSource = source
        updatePanelFrames()
    }

    init(
        onExpanded: @escaping @MainActor () -> Void = {},
        onDropSourceText: @escaping @MainActor (String) -> Void = { _ in },
        onDropTaskContent: @escaping @MainActor (IncomingContent) -> Void = { _ in },
        isCollectionEnabled: @escaping @MainActor () -> Bool = { true },
        isCollectionConfigured: @escaping @MainActor () -> Bool = { false },
        isTaskInputAvailable: @escaping @MainActor () -> Bool = { false },
        onCollectionStatusChanged: @escaping @MainActor (CollectionDropState) -> Void = { _ in },
        onTaskStatusChanged: @escaping @MainActor (CollectionDropState) -> Void = { _ in }
    ) {
        self.onExpanded = onExpanded
        self.onDropSourceText = onDropSourceText
        self.onDropTaskContent = onDropTaskContent
        self.onCollectionStatusChanged = onCollectionStatusChanged
        self.onTaskStatusChanged = onTaskStatusChanged
        collectionDropMachine = CollectionDropMachine(
            isCollectionEnabled: isCollectionEnabled,
            isConfigured: isCollectionConfigured,
            isTaskInputAvailable: isTaskInputAvailable
        )
        super.init()
        visibility.onVisibilityChanged = { [weak self] isVisible in
            self?.applyVisibility(isVisible)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(cardMenuDidBeginTracking), name: NSMenu.didBeginTrackingNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(cardMenuDidEndTracking), name: NSMenu.didEndTrackingNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(cardDidResignKey), name: NSWindow.didResignKeyNotification, object: nil
        )
    }

    func apply(
        preferences: PopupWorkspacePreferences,
        cardHeight: CGFloat,
        appearance: WorkspaceAppearance
    ) {
        pendingCardHeight = nil
        self.preferences = preferences.normalized
        self.cardHeight = cardHeight
        workspaceAppearance = appearance

        guard let (target, screen) = selectedEntry(),
              let triggerFrame = triggerFrame(for: target, on: screen) else {
            if triggerPanel != nil { tearDownPanels() }
            return
        }

        if triggerPanel == nil || isFloatingBall != target.isFloatingBall || (cardHeight > 0) != (cardPanel != nil) {
            tearDownPanels()
            isFloatingBall = target.isFloatingBall
            makePanels(triggerFrame: triggerFrame, screen: screen)
        }
        updatePanelFrames()
        applyAppearance()
    }

    func scheduleCardHeight(_ height: CGFloat) {
        let hasPendingUpdate = pendingCardHeight != nil
        pendingCardHeight = height
        guard !hasPendingUpdate else { return }

        // SwiftUI can report this height while AppKit is still laying out the
        // hosting view. Resizing the panel here would re-enter that layout.
        DispatchQueue.main.async { [weak self] in
            guard let self, let height = self.pendingCardHeight else { return }
            self.pendingCardHeight = nil
            guard height != self.cardHeight else { return }
            self.apply(preferences: self.preferences, cardHeight: height, appearance: self.workspaceAppearance)
        }
    }

    func stop() {
        pendingCardHeight = nil
        tearDownPanels()
        dropDismissTask?.cancel()
        taskStatusDismissTask?.cancel()
        collectionDropMachine.reset()
    }

    private func makePanels(triggerFrame: CGRect, screen: NSScreen) {
        let trigger = makePanel(frame: triggerFrame, styleMask: [.borderless, .nonactivatingPanel])
        let triggerBounds = NSRect(origin: .zero, size: triggerFrame.size)
        if isFloatingBall {
            trigger.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            trigger.contentView = FloatingBallView(
                frame: triggerBounds,
                entered: { [weak self] in self?.triggerEntered() },
                exited: { [weak self] in self?.triggerExited() },
                draggingEntered: { [weak self] info in self?.handleCollectionDragEntered(info) ?? [] },
                draggingExited: { [weak self] in self?.handleCollectionDragExited() },
                performDrop: { [weak self] info in self?.handleCollectionDrop(info) ?? false },
                pressed: { [weak self] in self?.openFloatingCard() },
                moved: { [weak self] center, finished in self?.moveFloatingBall(center: center, finished: finished) }
            )
        } else {
            trigger.contentView = HoverTrackingView(
                frame: triggerBounds,
                entered: { [weak self] in self?.triggerEntered() },
                exited: { [weak self] in self?.triggerExited() },
                draggingEntered: { [weak self] info in self?.handleCollectionDragEntered(info) ?? [] },
                draggingExited: { [weak self] in self?.handleCollectionDragExited() },
                performDrop: { [weak self] info in self?.handleCollectionDrop(info) ?? false }
            )
        }
        triggerPanel = trigger

        let anchorFrame = expandedTriggerFrame(on: screen, fallback: triggerFrame)
        if let frame = baseCardFrame(on: screen, triggerFrame: anchorFrame)?.frame {
            // AppKit can give a nonactivating panel a first responder while the
            // input method still belongs to the foreground application.
            let card = makePanel(frame: frame, styleMask: [.borderless])
            (card as? KeyablePanel)?.selectTranscript = { [weak self] in
                self?.onSelectTranscript?() ?? false
            }
            card.contentView = HoverTrackingView(
                frame: NSRect(origin: .zero, size: frame.size),
                entered: { [weak self] in
                    guard let self, self.visibility.isVisible,
                          let card = self.cardPanel, card.isVisible,
                          card.frame.contains(NSEvent.mouseLocation) else { return }
                    self.handle(.enteredCard)
                },
                exited: { [weak self] in self?.handle(.exitedCard) },
                draggingEntered: { [weak self] info in self?.handleCollectionDragEntered(info) ?? [] },
                draggingExited: { [weak self] in self?.handleCollectionDragExited() },
                performDrop: { [weak self] info in self?.handleCollectionDrop(info) ?? false }
            )
            cardPanel = card
        }
        attachCardContentIfNeeded()
        cardPanel?.orderOut(nil)
        updateTriggerPanel(trigger, frame: triggerFrame, dockedEdge: collapsedFloatingBallEdge)
        trigger.orderFrontRegardless()
    }

    private func triggerEntered() {
        // Resizing a trigger may deliver an event for its previous tracking area.
        guard !isDraggingFloatingBall, !suppressFloatingHoverUntilExit,
              triggerPanel?.frame.contains(NSEvent.mouseLocation) == true else { return }
        handle(.enteredTrigger)
    }

    private func triggerExited() {
        guard triggerPanel?.frame.contains(NSEvent.mouseLocation) != true else { return }
        suppressFloatingHoverUntilExit = false
        handle(.exitedTrigger)
    }

    private func openFloatingCard() {
        guard cardPanel != nil else {
            onOpenConfiguration?()
            return
        }
        handle(.activatedTrigger)
    }

    private func moveFloatingBall(center: CGPoint, finished: Bool) {
        guard isFloatingBall, let triggerPanel else { return }
        if !isDraggingFloatingBall {
            isDraggingFloatingBall = true
            dismissCardAfterAction()
        }
        let screens = NSScreen.screens
        let pointer = NSEvent.mouseLocation
        let screen = screens.first { $0.frame.contains(pointer) } ?? triggerPanel.screen
        guard let screen else {
            if finished { isDraggingFloatingBall = false }
            return
        }

        if finished {
            visibility.dismiss()
            isDraggingFloatingBall = false
            let position = FloatingBallLayout.settledPosition(ofCenter: center, in: screen.visibleFrame)
            let displayID = displayID(for: screen)
            preferences.floatingBallPosition = position
            preferences.floatingBallDisplayID = displayID
            let collapsedFrame = FloatingBallLayout.triggerFrame(in: screen.visibleFrame, position: position, isRevealed: false)
            suppressFloatingHoverUntilExit = collapsedFrame.contains(pointer)
            updatePanelFrames()
            onFloatingBallPositionChanged?(position, displayID)
        } else {
            let position = FloatingBallLayout.position(ofCenter: center, in: screen.visibleFrame)
            let frame = FloatingBallLayout.ballFrame(in: screen.visibleFrame, position: position)
            updateTriggerPanel(triggerPanel, frame: frame, dockedEdge: nil)
        }
    }

    func finishCollectionSubmission(_ result: CollectionSubmissionResult) {
        collectionDropMachine.finished(result)
        removeCollectionDropOverlay()
        onCollectionStatusChanged(collectionDropMachine.state)
        scheduleCollectionStatusDismissIfTerminal()
    }

    func setTaskStatus(_ status: CollectionDropState) {
        collectionDropMachine.updateTaskStatus(status)
        onTaskStatusChanged(collectionDropMachine.state)
        scheduleTaskStatusDismissIfTerminal()
    }

    func setCardContent(_ view: NSView, cardHeight: CGFloat) {
        pendingCardHeight = nil
        self.cardHeight = cardHeight
        if cardContentView != nil {
            visibility.send(.exitedComposer)
        }
        cardContentView?.removeFromSuperview()
        cardContentView = view
        updatePanelFrames()
        attachCardContentIfNeeded()
    }

    func setCardContent(_ view: NSView) {
        setCardContent(view, cardHeight: cardHeight)
    }

    private func tearDownPanels() {
        visibility.reset()
        trackedCardMenu = nil
        pointerReconciliationTask?.cancel()
        pointerReconciliationTask = nil
        isDraggingFloatingBall = false
        suppressFloatingHoverUntilExit = false
        collectionDragExitTask?.cancel()
        collectionDragExitTask = nil
        triggerPanel?.orderOut(nil)
        cardPanel?.orderOut(nil)
        triggerPanel = nil
        cardPanel = nil
        if let collectionDropOverlay {
            collectionDropOverlay.removeFromSuperview()
            self.collectionDropOverlay = nil
            collectionDropMachine.exited()
        }
    }

    private func updatePanelFrames() {
        guard !isDraggingFloatingBall, let (target, screen) = selectedEntry(),
              let triggerFrame = triggerFrame(for: target, on: screen),
              let triggerPanel else { return }

        updateTriggerPanel(triggerPanel, frame: triggerFrame, dockedEdge: collapsedFloatingBallEdge)
        let anchorFrame = expandedTriggerFrame(on: screen, fallback: triggerFrame)
        if let cardPanel, let base = baseCardFrame(on: screen, triggerFrame: anchorFrame) {
            let placement = cardPlacement(baseFrame: base.frame, triggerFrame: anchorFrame, screen: screen)
            onCardContentTopInsetChanged?(base.contentTopInset)
            onTranscriptPlacementChanged?(placement.side, placement.topInset)
            if cardPanel.frame != placement.frame {
                cardPanel.setFrame(placement.frame, display: true)
                resizeTrackingView(cardPanel.contentView, to: placement.frame.size)
            }
        }
        if collectionDropOverlay != nil { _ = presentCollectionDropState() }
    }

    private func triggerFrame(for target: WorkspaceEntryTarget, on screen: NSScreen) -> CGRect? {
        if target.isFloatingBall {
            return FloatingBallLayout.triggerFrame(
                in: screen.visibleFrame, position: preferences.floatingBallPosition, isRevealed: visibility.isVisible
            )
        }
        return NotchLayout.triggerFrame(screenFrame: screen.frame, safeTopInset: screen.safeAreaInsets.top)
    }

    private var collapsedFloatingBallEdge: FloatingBallEdge? {
        guard isFloatingBall, !visibility.isVisible else { return nil }
        return preferences.floatingBallPosition.edge
    }

    private func expandedTriggerFrame(on screen: NSScreen, fallback: CGRect) -> CGRect {
        guard isFloatingBall else { return fallback }
        return FloatingBallLayout.ballFrame(in: screen.visibleFrame, position: preferences.floatingBallPosition)
    }

    private func updateTriggerPanel(_ panel: NSPanel, frame: CGRect, dockedEdge: FloatingBallEdge?) {
        (panel.contentView as? FloatingBallView)?.dockedEdge = dockedEdge
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
            resizeTrackingView(panel.contentView, to: frame.size)
        }
    }

    private func baseCardFrame(on screen: NSScreen, triggerFrame: CGRect) -> (frame: CGRect, contentTopInset: CGFloat)? {
        guard cardHeight > 0 else { return nil }
        if isFloatingBall {
            let frame = FloatingBallLayout.cardFrame(
                in: screen.visibleFrame,
                ballFrame: triggerFrame,
                preferredSize: CGSize(width: NotchCardLayout.cardWidth, height: cardHeight)
            )
            return (frame, 0)
        }
        let contentTopInset = NotchLayout.cardContentTopInset(
            screenFrame: screen.frame,
            safeTopInset: screen.safeAreaInsets.top,
            auxiliaryTopLeftArea: screen.auxiliaryTopLeftArea,
            auxiliaryTopRightArea: screen.auxiliaryTopRightArea,
            leadingSection: preferences.workspaceCardSections.first,
            showsRefreshButton: preferences.showsWorkspaceRefreshButton,
            reservesCalendarSyncTime: preferences.activeCalendarProviders.contains(.weComCLI)
        )
        guard let frame = NotchLayout.cardFrame(
            screenFrame: screen.frame, safeTopInset: screen.safeAreaInsets.top, cardHeight: cardHeight + contentTopInset
        ) else { return nil }
        return (frame, contentTopInset)
    }

    private func cardPlacement(
        baseFrame: CGRect, triggerFrame: CGRect, screen: NSScreen
    ) -> (frame: CGRect, side: Int, topInset: CGFloat) {
        guard let transcriptSource, transcriptSource.isEnabled(in: preferences) else {
            return (baseFrame, 0, 0)
        }

        let width = NotchCardLayout.cardWidth
        let transcriptHeight = NotchCardLayout.transcriptHeight
        let spacing = NotchCardLayout.transcriptSpacing
        let visible = screen.visibleFrame
        let combinedWidth = width * 2 + spacing

        if isFloatingBall {
            let canPlaceSideBySide = combinedWidth <= visible.width
            let size = CGSize(
                width: canPlaceSideBySide ? combinedWidth : width,
                height: canPlaceSideBySide ? max(cardHeight, transcriptHeight) : cardHeight + spacing + transcriptHeight
            )
            let frame = FloatingBallLayout.cardFrame(in: visible, ballFrame: triggerFrame, preferredSize: size)
            let side = canPlaceSideBySide ? (triggerFrame.midX > frame.midX ? -1 : 1) : 0
            return (frame, side, 0)
        }

        let extraWidth = width + spacing
        let side: Int
        if baseFrame.maxX + extraWidth <= visible.maxX {
            side = 1
        } else if baseFrame.minX - extraWidth >= visible.minX {
            side = -1
        } else {
            side = 0
        }
        var frame = baseFrame
        let topInset = side == 0 ? 0 : max(0, baseFrame.maxY - visible.maxY)
        if side == 0 {
            frame.size.height += spacing + transcriptHeight
        } else {
            if side < 0 { frame.origin.x -= extraWidth }
            frame.size.width = combinedWidth
            frame.size.height = max(baseFrame.height, topInset + transcriptHeight)
        }
        frame.origin.y = baseFrame.maxY - frame.height
        return (frame, side, topInset)
    }

    private func resizeTrackingView(_ view: NSView?, to size: CGSize) {
        guard let view else { return }
        view.frame = NSRect(origin: .zero, size: size)
        view.needsLayout = true
        view.updateTrackingAreas()
    }

    private func selectedEntry() -> (WorkspaceEntryTarget, NSScreen)? {
        let screens = NSScreen.screens
        let preferredScreen = preferences.floatingBallDisplayID.flatMap { preferredID in
            screens.firstIndex { displayID(for: $0) == preferredID }
        }
        guard let target = WorkspaceEntryTarget.resolve(
            mode: preferences.workspaceEntryMode,
            safeTopInsets: screens.map(\.safeAreaInsets.top),
            preferredFloatingScreenIndex: preferredScreen
        ) else { return nil }
        return (target, screens[target.screenIndex])
    }

    private func displayID(for screen: NSScreen) -> String? {
        guard let displayNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let id = CGDisplayCreateUUIDFromDisplayID(displayNumber.uint32Value)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, id) as String
    }

    private func attachCardContentIfNeeded() {
        guard let cardPanel, let trackingView = cardPanel.contentView else { return }
        cardContentView?.removeFromSuperview()
        guard let cardContentView else { return }
        cardContentView.frame = trackingView.bounds
        cardContentView.autoresizingMask = [.width, .height]
        if let collectionDropOverlay {
            trackingView.addSubview(cardContentView, positioned: .below, relativeTo: collectionDropOverlay)
        } else {
            trackingView.addSubview(cardContentView)
        }
    }

    private func applyAppearance() {
        if let triggerPanel {
            WorkspaceAppearanceApplier.apply(workspaceAppearance, to: triggerPanel)
        }
        if let cardPanel {
            WorkspaceAppearanceApplier.apply(workspaceAppearance, to: cardPanel)
        }
    }

    func setComposerFocused(_ isFocused: Bool) {
        handle(isFocused ? .enteredComposer : .exitedComposer)
    }

    func activateChatComposer() -> Bool {
        guard let cardPanel, cardPanel.isVisible else { return false }
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        if !cardPanel.isKeyWindow { cardPanel.makeKey() }
        return true
    }

    func showCardForEditing() -> Bool {
        guard let cardPanel else { return false }
        handle(.activatedTrigger)
        guard activateChatComposer() else { return false }
        if cardPanel.isKeyWindow { visibility.setCardHeldOpen(true) }
        return true
    }

    func releaseEditingHold() {
        visibility.setCardHeldOpen(false)
    }

    func dismissCardAfterAction() {
        visibility.dismiss()
        // `dismiss()` normally reaches this panel through the visibility callback. External
        // app launches (Notion from the menu or a global shortcut) can make AppKit reorder
        // windows before that callback paints, so force the nonactivating panel out as well.
        // This targets only Nexus's own card; it never dismisses Notion or a system panel.
        pointerReconciliationTask?.cancel()
        pointerReconciliationTask = nil
        cardPanel?.resignKey()
        cardPanel?.orderOut(nil)
    }

    func setModalInteractionActive(_ isActive: Bool) {
        handle(isActive ? .beganModalInteraction : .endedModalInteraction)
    }

    func restoreChatComposerAfterModal() {
        setModalInteractionActive(false)
        _ = showCardForEditing()
    }

    @objc private func cardDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === cardPanel else { return }
        visibility.setCardHeldOpen(false)
    }

    @objc private func cardMenuDidBeginTracking(_ notification: Notification) {
        guard trackedCardMenu == nil, visibility.isVisible, let cardPanel,
              cardPanel.isKeyWindow || cardPanel.frame.contains(NSEvent.mouseLocation),
              let menu = notification.object as? NSMenu else { return }
        trackedCardMenu = ObjectIdentifier(menu)
        visibility.setCardMenuTracking(true)
    }

    @objc private func cardMenuDidEndTracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu,
              trackedCardMenu == ObjectIdentifier(menu) else { return }
        trackedCardMenu = nil
        visibility.setCardMenuTracking(false)
    }

    private func makePanel(frame: CGRect, styleMask: NSWindow.StyleMask) -> NSPanel {
        let panel = KeyablePanel(
            contentRect: frame,
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.ignoresMouseEvents = false
        panel.becomesKeyOnlyIfNeeded = styleMask.contains(.nonactivatingPanel)
        return panel
    }

    private func handle(_ event: HoverEvent) {
        guard !isDraggingFloatingBall else { return }
        visibility.send(event)
    }

    private func applyVisibility(_ isVisible: Bool) {
        if isFloatingBall, !isDraggingFloatingBall, let triggerPanel,
           let (target, screen) = selectedEntry(), target.isFloatingBall,
           let frame = triggerFrame(for: target, on: screen) {
            updateTriggerPanel(triggerPanel, frame: frame, dockedEdge: collapsedFloatingBallEdge)
        }
        if isVisible {
            cardPanel?.orderFrontRegardless()
            startPointerReconciliation()
            if cardPanel != nil { onExpanded() }
        } else {
            pointerReconciliationTask?.cancel()
            pointerReconciliationTask = nil
            cardPanel?.orderOut(nil)
            onDismissed?()
        }
    }

    private func startPointerReconciliation() {
        pointerReconciliationTask?.cancel()
        pointerReconciliationTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled, let self,
                      let triggerPanel = self.triggerPanel else { return }
                let location = NSEvent.mouseLocation
                self.visibility.reconcilePointer(
                    isInsideTrigger: triggerPanel.frame.contains(location),
                    isInsideCard: self.cardPanel?.frame.contains(location) ?? false
                )
            }
        }
    }

    private func handleCollectionDragEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        dropDismissTask?.cancel()
        dropDismissTask = nil
        collectionDragExitTask?.cancel()
        collectionDragExitTask = nil
        let state: CollectionDropState
        switch IncomingContentReader.read(from: info) {
        case let .httpsURL(url):
            state = collectionDropMachine.entered(url: url.absoluteString)
        case .text, .images, .invalidImage:
            state = collectionDropMachine.enteredTask()
        case .invalidURL:
            state = collectionDropMachine.entered(url: "http://invalid")
        case nil:
            state = collectionDropMachine.entered(url: "")
        }
        guard state.showsDragOverlay else {
            if collectionDropOverlay != nil { removeCollectionDropOverlay() }
            return []
        }
        let isPresented = presentCollectionDropState()
        return state.acceptsDrop && isPresented ? .copy : []
    }

    private func handleCollectionDragExited() {
        collectionDragExitTask?.cancel()
        collectionDragExitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let self else { return }
            self.collectionDragExitTask = nil
            self.collectionDropMachine.exited(
                isPointerInsideCollectionTarget: self.isPointerInsideCollectionTarget(),
                isDragStillActive: self.isCollectionDragStillActive
            )
            if self.collectionDropMachine.state == .idle {
                self.dropDismissTask?.cancel()
                self.dropDismissTask = nil
                self.removeCollectionDropOverlay()
            }
        }
    }

    private func isPointerInsideCollectionTarget() -> Bool {
        let location = NSEvent.mouseLocation
        return triggerPanel?.frame.contains(location) == true || (
            collectionDropOverlay != nil && cardPanel?.frame.contains(location) == true
        )
    }

    private var isCollectionDragStillActive: Bool {
        NSEvent.pressedMouseButtons != 0
    }

    private func handleCollectionDrop(_ info: NSDraggingInfo) -> Bool {
        guard let content = IncomingContentReader.read(from: info) else {
            removeCollectionDropOverlay()
            onCollectionStatusChanged(collectionDropMachine.state)
            scheduleCollectionStatusDismissIfTerminal()
            return false
        }

        switch content {
        case let .httpsURL(url):
            guard collectionDropMachine.dropped(url: url.absoluteString) else {
                removeCollectionDropOverlay()
                onCollectionStatusChanged(collectionDropMachine.state)
                scheduleCollectionStatusDismissIfTerminal()
                return false
            }
            removeCollectionDropOverlay()
            onCollectionStatusChanged(collectionDropMachine.state)
            onDropSourceText(url.absoluteString)
            return true

        case .invalidURL:
            _ = collectionDropMachine.dropped(url: "http://invalid")
            removeCollectionDropOverlay()
            onCollectionStatusChanged(collectionDropMachine.state)
            scheduleCollectionStatusDismissIfTerminal()
            return false

        case .text, .images, .invalidImage:
            guard collectionDropMachine.droppedTask() else {
                removeCollectionDropOverlay()
                onTaskStatusChanged(collectionDropMachine.state)
                scheduleTaskStatusDismissIfTerminal()
                return false
            }
            removeCollectionDropOverlay()
            onTaskStatusChanged(collectionDropMachine.state)
            scheduleTaskStatusDismissIfTerminal()
            onDropTaskContent(content)
            return true
        }
    }

    @discardableResult
    private func presentCollectionDropState() -> Bool {
        guard let (_, screen) = selectedEntry(), let triggerPanel, let cardPanel,
              let trackingView = cardPanel.contentView as? HoverTrackingView,
              let frame = baseCardFrame(on: screen, triggerFrame: expandedTriggerFrame(on: screen, fallback: triggerPanel.frame))?.frame else {
            return false
        }

        cardPanel.setFrame(frame, display: true)
        resizeTrackingView(trackingView, to: frame.size)
        let overlay: CollectionDropOverlayView
        if let collectionDropOverlay {
            overlay = collectionDropOverlay
        } else {
            overlay = CollectionDropOverlayView(
                frame: trackingView.bounds,
                draggingEntered: { [weak self] info in self?.handleCollectionDragEntered(info) ?? [] },
                draggingExited: { [weak self] in self?.handleCollectionDragExited() },
                performDrop: { [weak self] info in self?.handleCollectionDrop(info) ?? false }
            )
            overlay.autoresizingMask = [.width, .height]
            trackingView.addSubview(overlay)
            collectionDropOverlay = overlay
        }
        overlay.frame = trackingView.bounds
        overlay.render(collectionDropMachine.state)
        visibility.send(.enteredCard)
        cardPanel.orderFrontRegardless()
        return true
    }

    private func scheduleCollectionStatusDismissIfTerminal() {
        switch collectionDropMachine.state {
        case .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu, .savedLinkOnly, .notConfigured, .invalidLink, .unconfirmed, .failed, .failedWithMessage:
            break
        case .idle, .ready, .submitting, .transcribing, .transcriptionReady, .transcriptionFailed,
             .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured, .clipboardRouteDisabled,
             .readyTask, .taskInputUnavailable, .recognizingTask, .taskAdded, .noActionableTask,
             .imageTextNotFound, .unreadableImage, .taskFailed:
            // Clipboard-only notices are timed by AppDelegate, not this drag state machine.
            return
        }
        dropDismissTask?.cancel()
        dropDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled, let self else { return }
            self.collectionDropMachine.reset()
            self.onCollectionStatusChanged(.idle)
            self.dropDismissTask = nil
        }
    }

    private func scheduleTaskStatusDismissIfTerminal() {
        taskStatusDismissTask?.cancel()
        taskStatusDismissTask = nil
        switch collectionDropMachine.state {
        case .taskInputUnavailable, .taskAdded, .noActionableTask, .imageTextNotFound, .unreadableImage, .taskFailed:
            break
        case .idle, .ready, .notConfigured, .invalidLink, .submitting, .transcribing, .transcriptionReady, .transcriptionFailed,
             .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu,
             .savedLinkOnly, .unconfirmed, .failed, .failedWithMessage, .clipboardEmpty, .clipboardInvalidLink,
             .clipboardNotConfigured, .clipboardRouteDisabled, .readyTask, .recognizingTask:
            return
        }

        let statusToDismiss = collectionDropMachine.state
        taskStatusDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.collectionDropMachine.state == statusToDismiss {
                self.collectionDropMachine.reset()
            }
            self.onTaskStatusChanged(.idle)
            self.taskStatusDismissTask = nil
        }
    }

    private func removeCollectionDropOverlay() {
        if let collectionDropOverlay {
            collectionDropOverlay.removeFromSuperview()
            self.collectionDropOverlay = nil
            updatePanelFrames()
        }
        let location = NSEvent.mouseLocation
        visibility.reconcilePointer(
            isInsideTrigger: triggerPanel?.frame.contains(location) == true,
            isInsideCard: cardPanel?.frame.contains(location) == true
        )
    }
}

private extension CollectionDropState {
    var acceptsDrop: Bool {
        switch self {
        case .ready, .readyTask:
            true
        case .idle, .notConfigured, .invalidLink, .submitting, .transcribing, .transcriptionReady, .transcriptionFailed,
             .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu, .savedLinkOnly,
             .unconfirmed, .failed, .failedWithMessage, .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured, .clipboardRouteDisabled,
             .taskInputUnavailable, .recognizingTask, .taskAdded, .noActionableTask, .imageTextNotFound,
             .unreadableImage, .taskFailed:
            false
        }
    }
}

private final class KeyablePanel: NSPanel {
    var selectTranscript: (() -> Bool)?
    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let editor = firstResponder as? QuickCaptureTextView, editor.handleQuickCaptureKey(event) {
            return true
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()
        if modifiers == [.command, .shift], key == "z",
           let editor = firstResponder as? NSTextView, editor.undoManager?.canRedo == true {
            editor.undoManager?.redo()
            return true
        }
        guard modifiers == .command else { return super.performKeyEquivalent(with: event) }
        if let editor = firstResponder as? NSTextView {
            switch key {
            case "a": editor.selectAll(nil)
            case "c": editor.copy(nil)
            case "v" where editor.isEditable: editor.paste(nil)
            case "x" where editor.isEditable: editor.cut(nil)
            case "z" where editor.undoManager?.canUndo == true: editor.undoManager?.undo()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        if key == "a", selectTranscript?() == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

class HoverTrackingView: NSView {
    private let entered: () -> Void
    private let exited: () -> Void
    private let draggingEnteredHandler: ((NSDraggingInfo) -> NSDragOperation)?
    private let draggingExitedHandler: (() -> Void)?
    private let performDropHandler: ((NSDraggingInfo) -> Bool)?
    private var trackingArea: NSTrackingArea?

    init(
        frame: NSRect,
        entered: @escaping () -> Void,
        exited: @escaping () -> Void,
        draggingEntered: ((NSDraggingInfo) -> NSDragOperation)? = nil,
        draggingExited: (() -> Void)? = nil,
        performDrop: ((NSDraggingInfo) -> Bool)? = nil
    ) {
        self.entered = entered
        self.exited = exited
        draggingEnteredHandler = draggingEntered
        draggingExitedHandler = draggingExited
        performDropHandler = performDrop
        super.init(frame: frame)
        if draggingEntered != nil {
            registerForDraggedTypes(IncomingContentReader.registeredPasteboardTypes)
        }
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func updateTrackingAreas() {
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        entered()
    }

    override func mouseExited(with event: NSEvent) {
        exited()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEnteredHandler?(sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        draggingExitedHandler?()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        performDropHandler?(sender) ?? false
    }
}

private final class FloatingBallView: HoverTrackingView {
    private let icon = Bundle.main.url(forResource: "FloatingBallIcon", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage
    private let pressed: () -> Void
    private let moved: (CGPoint, Bool) -> Void
    var dockedEdge: FloatingBallEdge? {
        didSet { if oldValue != dockedEdge { needsDisplay = true } }
    }
    private var pointerStart: CGPoint?
    private var centerStart: CGPoint = .zero
    private var didDrag = false

    init(
        frame: NSRect,
        entered: @escaping () -> Void,
        exited: @escaping () -> Void,
        draggingEntered: @escaping (NSDraggingInfo) -> NSDragOperation,
        draggingExited: @escaping () -> Void,
        performDrop: @escaping (NSDraggingInfo) -> Bool,
        pressed: @escaping () -> Void,
        moved: @escaping (CGPoint, Bool) -> Void
    ) {
        self.pressed = pressed
        self.moved = moved
        super.init(
            frame: frame, entered: entered, exited: exited, draggingEntered: draggingEntered,
            draggingExited: draggingExited, performDrop: performDrop
        )
        toolTip = "悬停打开 Nexus 工作台，拖动调整位置"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(NexusEdition.current.displayName) 工作台悬浮球")
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds).addClip()

        NSGraphicsContext.current?.imageInterpolation = .high
        icon?.draw(in: artworkBounds)
    }

    private var artworkBounds: CGRect {
        guard let dockedEdge else { return bounds }
        let diameter = max(bounds.width, bounds.height)
        let x = dockedEdge == .left ? bounds.maxX - diameter : bounds.minX
        let y = dockedEdge == .bottom ? bounds.maxY - diameter : bounds.minY
        return CGRect(x: x, y: y, width: diameter, height: diameter)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        pressed()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        guard let frame = window?.frame else { return }
        pointerStart = NSEvent.mouseLocation
        centerStart = CGPoint(x: frame.midX, y: frame.midY)
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pointerStart else { return }
        let pointer = NSEvent.mouseLocation
        guard didDrag || hypot(pointer.x - pointerStart.x, pointer.y - pointerStart.y) >= 4 else { return }
        didDrag = true
        NSCursor.closedHand.set()
        moved(ballCenter(at: pointer, startingAt: pointerStart), false)
    }

    override func mouseUp(with event: NSEvent) {
        guard let pointerStart else { return }
        self.pointerStart = nil
        if didDrag {
            moved(ballCenter(at: NSEvent.mouseLocation, startingAt: pointerStart), true)
            NSCursor.openHand.set()
        } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
            pressed()
        }
    }

    private func ballCenter(at pointer: CGPoint, startingAt start: CGPoint) -> CGPoint {
        CGPoint(x: centerStart.x + pointer.x - start.x, y: centerStart.y + pointer.y - start.y)
    }
}

private final class CollectionDropOverlayView: NSView {
    private let icon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let draggingEnteredHandler: (NSDraggingInfo) -> NSDragOperation
    private let draggingExitedHandler: () -> Void
    private let performDropHandler: (NSDraggingInfo) -> Bool

    init(
        frame frameRect: NSRect,
        draggingEntered: @escaping (NSDraggingInfo) -> NSDragOperation,
        draggingExited: @escaping () -> Void,
        performDrop: @escaping (NSDraggingInfo) -> Bool
    ) {
        draggingEnteredHandler = draggingEntered
        draggingExitedHandler = draggingExited
        performDropHandler = performDrop
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.58).cgColor
        registerForDraggedTypes(IncomingContentReader.registeredPasteboardTypes)

        icon.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)
        icon.contentTintColor = .white
        icon.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.textColor = .white
        detailLabel.font = .systemFont(ofSize: 13)
        detailLabel.alignment = .center
        detailLabel.textColor = NSColor.white.withAlphaComponent(0.78)
        detailLabel.lineBreakMode = .byTruncatingMiddle

        let textStack = NSStackView(views: [titleLabel, detailLabel])
        textStack.orientation = .vertical
        textStack.alignment = .centerX
        textStack.spacing = 5
        let stack = NSStackView(views: [icon, textStack])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEnteredHandler(sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        draggingExitedHandler()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        performDropHandler(sender)
    }

    func render(_ state: CollectionDropState) {
        let presentation = CollectionDropPresentation(state)
        let symbolName: String
        switch state {
        case .readyTask, .taskInputUnavailable:
            symbolName = "sparkles"
        case .idle, .ready, .notConfigured, .invalidLink, .submitting, .transcribing, .transcriptionReady, .transcriptionFailed,
             .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu,
             .savedLinkOnly, .unconfirmed, .failed, .failedWithMessage, .clipboardEmpty, .clipboardInvalidLink,
             .clipboardNotConfigured, .clipboardRouteDisabled, .recognizingTask, .taskAdded, .noActionableTask,
             .imageTextNotFound, .unreadableImage, .taskFailed:
            symbolName = "link"
        }
        icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        titleLabel.stringValue = presentation.title
        detailLabel.stringValue = presentation.detail
    }
}
