import CoreGraphics
import Foundation
import NotchUsageCore

@MainActor
enum FloatingBallTests {
    static func run() {
        TestCase.run("automatic entry selects the notch, then falls back to a floating ball") {
            TestCase.expectEqual(WorkspaceEntryTarget.resolve(mode: .automatic, safeTopInsets: [0, 32]), .notch(1))
            TestCase.expectEqual(WorkspaceEntryTarget.resolve(mode: .automatic, safeTopInsets: [0, 0]), .floatingBall(0))
        }
        TestCase.run("forced floating entry uses its saved display when present") {
            TestCase.expectEqual(WorkspaceEntryTarget.resolve(mode: .floatingBall, safeTopInsets: [32, 0], preferredFloatingScreenIndex: 1), .floatingBall(1))
            TestCase.expectEqual(WorkspaceEntryTarget.resolve(mode: .floatingBall, safeTopInsets: [32], preferredFloatingScreenIndex: 1), .floatingBall(0))
        }
        TestCase.run("disabled entry or missing displays never produce a target") {
            TestCase.expectNil(WorkspaceEntryTarget.resolve(mode: .disabled, safeTopInsets: [0, 32]))
            TestCase.expectNil(WorkspaceEntryTarget.resolve(mode: .floatingBall, safeTopInsets: []))
        }
        TestCase.run("floating ball position round trips on an offset display and stays inside its work area") {
            let visible = CGRect(x: -1500, y: 55, width: 1500, height: 840)
            let position = FloatingBallPosition(x: 0.35, y: 0.6)
            let frame = FloatingBallLayout.ballFrame(in: visible, position: position)
            let restored = FloatingBallLayout.position(ofCenter: CGPoint(x: frame.midX, y: frame.midY), in: visible)
            TestCase.expectEqual(abs(restored.x - position.x) < 0.0001, true)
            TestCase.expectEqual(abs(restored.y - position.y) < 0.0001, true)
            let clamped = FloatingBallLayout.position(ofCenter: CGPoint(x: 200, y: -30), in: visible)
            TestCase.expectEqual(clamped, FloatingBallPosition(x: 1, y: 0))
            TestCase.expectEqual(visible.contains(FloatingBallLayout.ballFrame(in: visible, position: clamped)), true)
        }
        TestCase.run("dragging close to an edge docks the ball while dragging toward the middle leaves it free") {
            let visible = CGRect(x: -1200, y: 45, width: 1200, height: 740)
            let edge = FloatingBallLayout.settledPosition(ofCenter: CGPoint(x: -1180, y: 420), in: visible)
            TestCase.expectEqual(edge.edge, .left)
            TestCase.expectEqual(edge.x, 0)
            let center = FloatingBallLayout.settledPosition(ofCenter: CGPoint(x: -600, y: 420), in: visible)
            TestCase.expectNil(center.edge)
        }
        TestCase.run("docked presets expose about two fifths of the ball at the screen edge") {
            let visible = CGRect(x: -800, y: 55, width: 800, height: 785)
            for anchor in FloatingBallAnchor.allCases {
                let position = anchor.position
                let ball = FloatingBallLayout.ballFrame(in: visible, position: position)
                let handle = FloatingBallLayout.triggerFrame(in: visible, position: position, isRevealed: false)
                TestCase.expectEqual(ball.contains(handle), true)
                TestCase.expectEqual(visible.contains(handle), true)
                TestCase.expectEqual(min(handle.width, handle.height), 18)
                TestCase.expectEqual(max(handle.width, handle.height), ball.width)
                switch position.edge {
                case .left: TestCase.expectEqual(handle.minX, visible.minX)
                case .right: TestCase.expectEqual(handle.maxX, visible.maxX)
                case .bottom: TestCase.expectEqual(handle.minY, visible.minY)
                case .top: TestCase.expectEqual(handle.maxY, visible.maxY)
                case nil: TestCase.expectEqual(position.edge != nil, true)
                }
            }
        }
        TestCase.run("floating cards stay inside the work area at every preset and leave the ball uncovered") {
            let visible = CGRect(x: -1200, y: 70, width: 1200, height: 720)
            for anchor in FloatingBallAnchor.allCases {
                let ball = FloatingBallLayout.ballFrame(in: visible, position: anchor.position)
                for width in [380.0, 768.0] {
                    let card = FloatingBallLayout.cardFrame(in: visible, ballFrame: ball, preferredSize: CGSize(width: width, height: 420))
                    TestCase.expectEqual(visible.contains(card), true)
                    TestCase.expectEqual(card.intersects(ball), false)
                }
            }
        }
        TestCase.run("oversize cards shrink their viewport to the screen") {
            let visible = CGRect(x: -700, y: 40, width: 700, height: 490)
            let ball = FloatingBallLayout.ballFrame(in: visible, position: FloatingBallAnchor.bottomRight.position)
            let card = FloatingBallLayout.cardFrame(in: visible, ballFrame: ball, preferredSize: CGSize(width: 380, height: 760))
            TestCase.expectEqual(card.height, visible.height)
            TestCase.expectEqual(visible.contains(card), true)
            TestCase.expectEqual(card.intersects(ball), false)
        }
        TestCase.run("existing display preferences migrate without losing their opt-out") {
            for enabled in [true, false] {
                let data = Data("""
                {"notchEnabled":\(enabled),"codexUsageEnabled":true,"tickTickTasksEnabled":true,"quickAddEnabled":true,"appearance":"dark"}
                """.utf8)
                let preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
                TestCase.expectEqual(preferences.workspaceEntryMode, enabled ? .automatic : .disabled)
                TestCase.expectEqual(preferences.appearance, .dark)
            }
        }
        TestCase.run("floating mode, custom position and display survive a local preference save") {
            let directory = "NexusFloatingBallTests-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: directory)!
            defer { defaults.removePersistentDomain(forName: directory) }
            var preferences = PopupWorkspacePreferences.default
            preferences.workspaceEntryMode = .floatingBall
            preferences.floatingBallPosition = FloatingBallPosition(x: 0, y: 0.42, edge: .left)
            preferences.floatingBallDisplayID = "secondary"
            try UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).save(preferences)
            let reloaded = try UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).load()
            TestCase.expectEqual(reloaded, preferences)
            TestCase.expectEqual(NotchCardLayout.resolve(preferences: reloaded, taskCount: 0, hasTickTickMessage: false).showsCard, true)
        }
    }
}
