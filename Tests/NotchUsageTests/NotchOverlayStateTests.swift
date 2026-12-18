import Foundation
import CoreGraphics
import NotchUsageCore

@MainActor
enum NotchOverlayStateTests {
    static func runScreenSelection() {
        TestCase.run("notch screen selection ignores an external display before the built-in display") {
            TestCase.expectEqual(
                NotchScreenSelector.preferredScreenIndex(safeTopInsets: [0, 32]),
                1
            )
        }
        TestCase.run("notch screen selection is unavailable when no display has a notch") {
            TestCase.expectNil(NotchScreenSelector.preferredScreenIndex(safeTopInsets: [0, 0]))
        }
    }

    // 200 ms is the minimum hover duration. The main actor can start the
    // pending show task later, so observe completion with a bounded wait.
    private static func waitForHover(_ machine: HoverVisibilityMachine) async throws {
        let deadline = ContinuousClock.now + .seconds(1)
        while !machine.isVisible && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    static func run() async {
        runScreenSelection()
        await TestCase.run("sweeping across the trigger never opens the card") {
            var transitions: [Bool] = []
            let machine = HoverVisibilityMachine(onVisibilityChanged: { transitions.append($0) })
            machine.send(.enteredTrigger)
            machine.send(.exitedTrigger)
            try await Task.sleep(for: .milliseconds(450))
            TestCase.expectEqual(transitions, [])
        }
        await TestCase.run("hover opens the card only after a continuous stay on the trigger") {
            var transitions: [Bool] = []
            let start = ContinuousClock.now
            let machine = HoverVisibilityMachine(onVisibilityChanged: { visible in
                TestCase.expectEqual(start.duration(to: .now) >= .milliseconds(200), true)
                transitions.append(visible)
            })
            machine.send(.enteredTrigger)
            try await waitForHover(machine)
            TestCase.expectEqual(transitions, [true])
        }
        await TestCase.run("hover checks the live pointer when AppKit misses an exit") {
            let machine = HoverVisibilityMachine(isPointerOverTrigger: { false })
            machine.send(.enteredTrigger)
            try await Task.sleep(for: .milliseconds(450))
            TestCase.expectEqual(machine.isVisible, false)
            machine.reconcilePointer(isInsideTrigger: true, isInsideCard: false)
            TestCase.expectEqual(machine.isVisible, false)
        }
        await TestCase.run("主动收起后，重复进入通知不会触发悬停，真正移出后可以重新展开") {
            var transitions: [Bool] = []
            let machine = HoverVisibilityMachine(onVisibilityChanged: { transitions.append($0) })
            machine.send(.activatedTrigger)
            machine.dismiss(suppressingTriggerUntilExit: true)
            machine.send(.enteredTrigger)
            try await Task.sleep(for: .milliseconds(260))
            TestCase.expectEqual(machine.isVisible, false)
            TestCase.expectEqual(transitions, [true, false])

            machine.send(.exitedTrigger)
            machine.send(.enteredTrigger)
            try await waitForHover(machine)
            TestCase.expectEqual(machine.isVisible, true)
            TestCase.expectEqual(transitions, [true, false, true])
        }
        await TestCase.run("activating the trigger opens immediately and clears pending hover") {
            let machine = HoverVisibilityMachine()
            machine.send(.enteredTrigger)
            machine.send(.activatedTrigger)
            TestCase.expectEqual(machine.isVisible, true)
            machine.dismiss()
            try await Task.sleep(for: .milliseconds(450))
            TestCase.expectEqual(machine.isVisible, false)
        }
        await TestCase.run("starting a modal interaction clears pending hover") {
            let machine = HoverVisibilityMachine()
            machine.send(.enteredTrigger)
            machine.send(.beganModalInteraction)
            machine.send(.endedModalInteraction)
            try await Task.sleep(for: .milliseconds(450))
            TestCase.expectEqual(machine.isVisible, false)
        }
        await TestCase.run("entering card cancels pending hide") {
            try await enteringCardCancelsPendingHide()
        }
        await TestCase.run("visibility callback expands once and closes once") {
            try await visibilityCallbackExpandsOnceAndClosesOnce()
        }
        await TestCase.run("automatically focused composer does not prevent hiding") {
            try await focusedComposerDoesNotPreventHiding()
        }
        await TestCase.run("pointer reconciliation recovers missed exit without delaying hide") {
            try await pointerReconciliationRecoversMissedExit()
        }
        await TestCase.run("pointer reconciliation hides automatically focused composer") {
            try await pointerReconciliationHidesFocusedComposer()
        }
        await TestCase.run("card stays visible while its menu is used beyond the card edge") {
            try await cardStaysVisibleWhileMenuTracks()
        }
        await TestCase.run("modal interaction hides card and blocks hover until dismissed") {
            try await modalInteractionHidesCardUntilDismissed()
        }
        await TestCase.run("returning from the attachment picker keeps the card open until the window loses focus") {
            let machine = HoverVisibilityMachine(hideDelay: 0.04)
            machine.send(.activatedTrigger)
            machine.send(.beganModalInteraction)
            machine.send(.endedModalInteraction)
            machine.send(.activatedTrigger)
            machine.setCardHeldOpen(true)
            machine.reconcilePointer(isInsideTrigger: false, isInsideCard: false)
            try await Task.sleep(for: .milliseconds(80))
            TestCase.expectEqual(machine.isVisible, true)
            machine.setCardHeldOpen(false)
            try await Task.sleep(for: .milliseconds(80))
            TestCase.expectEqual(machine.isVisible, false)
        }
        await TestCase.run("repeated exit events do not postpone closing") {
            try await repeatedExitEventsDoNotPostponeClosing()
        }
        await TestCase.run("reset clears stale interaction state") {
            try await resetClearsStaleInteractionState()
        }
        await TestCase.run("收起等待期间打开菜单并保持编辑，最后一项解除后只收起一次") {
            var transitions: [Bool] = []
            let machine = HoverVisibilityMachine(hideDelay: 0.04, onVisibilityChanged: { transitions.append($0) })
            machine.send(.enteredCard)
            machine.send(.exitedCard)
            machine.setCardMenuTracking(true)
            machine.setCardHeldOpen(true)
            machine.setCardMenuTracking(false)
            try await Task.sleep(for: .milliseconds(80))
            TestCase.expectEqual(transitions, [true])
            TestCase.expectEqual(machine.isVisible, true)

            machine.setCardHeldOpen(false)
            machine.send(.exitedCard)
            try await Task.sleep(for: .milliseconds(80))
            TestCase.expectEqual(transitions, [true, false])
            TestCase.expectEqual(machine.isVisible, false)
        }
        TestCase.run("explicit action dismissal closes the card immediately") {
            explicitActionDismissalClosesCardImmediately()
        }
        TestCase.run("notch actions accept the first click before the panel has focus") {
            notchActionsAcceptFirstClickBeforePanelFocus()
        }
        TestCase.run("task composer is writable only for a loaded writable default project") {
            taskComposerWriteAvailability()
        }
        TestCase.run("no notch returns no trigger frame") {
            noNotchReturnsNoTriggerFrame()
        }
        TestCase.run("notch trigger is centered at screen top") {
            notchTriggerIsCenteredAtScreenTop()
        }
        TestCase.run("notch card uses the compact task layout") {
            notchCardUsesCompactTaskLayout()
        }
        TestCase.run("collection overlay uses the original popup frame") {
            collectionOverlayUsesOriginalPopupFrame()
        }
    }

    private static func enteringCardCancelsPendingHide() async throws {
        let machine = HoverVisibilityMachine(hideDelay: 0.04)
        machine.send(.activatedTrigger)
        machine.send(.exitedTrigger)
        machine.send(.enteredCard)
        try await Task.sleep(nanoseconds: 80_000_000)

        TestCase.expectEqual(machine.isVisible, true)
    }

    private static func visibilityCallbackExpandsOnceAndClosesOnce() async throws {
        var transitions: [Bool] = []
        let machine = HoverVisibilityMachine(hideDelay: 0.04, onVisibilityChanged: { transitions.append($0) })

        machine.send(.activatedTrigger)
        machine.send(.enteredCard)
        machine.send(.exitedTrigger)
        machine.send(.exitedCard)
        try await Task.sleep(nanoseconds: 80_000_000)

        TestCase.expectEqual(transitions, [true, false])
        TestCase.expectEqual(machine.isVisible, false)
    }

    private static func focusedComposerDoesNotPreventHiding() async throws {
        let machine = HoverVisibilityMachine(hideDelay: 0.04)
        machine.send(.activatedTrigger)
        machine.send(.enteredComposer)
        machine.send(.exitedTrigger)
        try await Task.sleep(nanoseconds: 80_000_000)
        TestCase.expectEqual(machine.isVisible, false)
    }

    private static func pointerReconciliationRecoversMissedExit() async throws {
        let machine = HoverVisibilityMachine(hideDelay: 0.04)
        machine.send(.activatedTrigger)
        machine.send(.enteredCard)
        machine.reconcilePointer(isInsideTrigger: false, isInsideCard: false)
        try await Task.sleep(nanoseconds: 25_000_000)
        machine.reconcilePointer(isInsideTrigger: false, isInsideCard: false)
        try await Task.sleep(nanoseconds: 35_000_000)
        TestCase.expectEqual(machine.isVisible, false)
    }

    private static func pointerReconciliationHidesFocusedComposer() async throws {
        let machine = HoverVisibilityMachine(hideDelay: 0.04)
        machine.send(.enteredCard)
        machine.send(.enteredComposer)
        machine.reconcilePointer(isInsideTrigger: false, isInsideCard: false)
        try await Task.sleep(nanoseconds: 60_000_000)
        TestCase.expectEqual(machine.isVisible, false)
    }

    private static func cardStaysVisibleWhileMenuTracks() async throws {
        let machine = HoverVisibilityMachine(hideDelay: 0.04)
        machine.send(.enteredCard)
        machine.setCardMenuTracking(true)
        machine.reconcilePointer(isInsideTrigger: false, isInsideCard: false)
        try await Task.sleep(nanoseconds: 80_000_000)
        TestCase.expectEqual(machine.isVisible, true)

        machine.setCardMenuTracking(false)
        try await Task.sleep(nanoseconds: 80_000_000)
        TestCase.expectEqual(machine.isVisible, false)
    }

    private static func repeatedExitEventsDoNotPostponeClosing() async throws {
        let machine = HoverVisibilityMachine(hideDelay: 0.08)
        machine.send(.enteredCard)
        machine.send(.exitedCard)
        for _ in 0..<5 {
            try await Task.sleep(nanoseconds: 25_000_000)
            machine.send(.exitedCard)
        }
        TestCase.expectEqual(machine.isVisible, false)
    }

    private static func modalInteractionHidesCardUntilDismissed() async throws {
        let machine = HoverVisibilityMachine(hideDelay: 0.04)
        machine.send(.enteredCard)
        machine.send(.beganModalInteraction)
        TestCase.expectEqual(machine.isVisible, false)
        machine.send(.enteredTrigger)
        machine.reconcilePointer(isInsideTrigger: true, isInsideCard: true)
        TestCase.expectEqual(machine.isVisible, false)
        machine.reconcilePointer(isInsideTrigger: false, isInsideCard: false)
        machine.send(.endedModalInteraction)
        TestCase.expectEqual(machine.isVisible, false)
        machine.send(.enteredTrigger)
        try await waitForHover(machine)
        TestCase.expectEqual(machine.isVisible, true)
    }

    private static func resetClearsStaleInteractionState() async throws {
        let machine = HoverVisibilityMachine(hideDelay: 0.04)
        machine.send(.activatedTrigger)
        machine.send(.enteredComposer)
        machine.reset()
        TestCase.expectEqual(machine.isVisible, false)
        machine.send(.enteredCard)
        machine.send(.exitedCard)
        try await Task.sleep(nanoseconds: 60_000_000)
        TestCase.expectEqual(machine.isVisible, false)
    }

    private static func explicitActionDismissalClosesCardImmediately() {
        let machine = HoverVisibilityMachine()
        machine.send(.enteredCard)

        machine.dismiss()

        TestCase.expectEqual(machine.isVisible, false)
    }

    private static func notchActionsAcceptFirstClickBeforePanelFocus() {
        TestCase.expectEqual(NotchFirstMousePolicy.acceptsFirstClick(panelIsKey: false), true)
        TestCase.expectEqual(NotchFirstMousePolicy.acceptsFirstClick(panelIsKey: true), true)
    }

    private static func taskComposerWriteAvailability() {
        let writableSnapshot = TickTickTaskSnapshot(
            tasks: [],
            projects: [TickTickProject(id: "inbox", name: "收集箱", permission: "write")],
            defaultProjectID: "inbox",
            fetchedAt: .now
        )
        let noProjectSnapshot = TickTickTaskSnapshot(
            tasks: [],
            projects: [],
            defaultProjectID: nil,
            fetchedAt: .now
        )

        TestCase.expectEqual(TickTickLoadState.loaded(writableSnapshot, warning: nil).canWriteTasks, true)
        TestCase.expectEqual(TickTickLoadState.loaded(noProjectSnapshot, warning: nil).canWriteTasks, false)
        TestCase.expectEqual(TickTickLoadState.incompatible(cached: writableSnapshot, message: "不兼容").canWriteTasks, false)
        TestCase.expectEqual(TickTickLoadState.reconnectRequired(cached: writableSnapshot).canWriteTasks, false)
    }

    private static func noNotchReturnsNoTriggerFrame() {
        let frame = NotchLayout.triggerFrame(
            screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956),
            safeTopInset: 0
        )

        TestCase.expectNil(frame)
    }

    private static func notchTriggerIsCenteredAtScreenTop() {
        let frame = NotchLayout.triggerFrame(
            screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956),
            safeTopInset: 32
        )

        TestCase.expectEqual(frame, CGRect(x: 625, y: 924, width: 220, height: 32))
    }

    private static func notchCardUsesCompactTaskLayout() {
        let frame = NotchLayout.cardFrame(
            screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956),
            safeTopInset: 32
        )

        TestCase.expectEqual(frame, CGRect(x: 545, y: 626, width: 380, height: 330))
    }

    private static func collectionOverlayUsesOriginalPopupFrame() {
        let screenFrame = CGRect(x: 0, y: 0, width: 1470, height: 956)
        guard let popupFrame = NotchLayout.cardFrame(
            screenFrame: screenFrame,
            safeTopInset: 32,
            cardHeight: 330
        ), let overlayFrame = NotchLayout.collectionOverlayFrame(
            screenFrame: screenFrame,
            safeTopInset: 32,
            cardHeight: 330
        ) else {
            fatalError("Expected a regular popup frame and its collection overlay frame")
        }

        TestCase.expectEqual(overlayFrame, popupFrame)
    }
}
