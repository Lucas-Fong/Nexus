import Foundation
import NotchUsageCore

@MainActor
enum LaunchPresentationPolicyTests {
    static func run() {
        TestCase.run("reopening does not open settings with a visible menu entry") {
            TestCase.expectEqual(
                LaunchPresentationPolicy.shouldOpenSettings(isReopen: true, hasVisibleEntry: true),
                false
            )
        }
        TestCase.run("reopening does not open settings without a visible menu entry") {
            TestCase.expectEqual(
                LaunchPresentationPolicy.shouldOpenSettings(isReopen: true, hasVisibleEntry: false),
                false
            )
        }
        TestCase.run("first launch does not open settings without a visible menu entry") {
            TestCase.expectEqual(
                LaunchPresentationPolicy.shouldOpenSettings(isReopen: false, hasVisibleEntry: false),
                false
            )
        }
        TestCase.run("first launch does not open settings with a visible menu entry") {
            TestCase.expectEqual(
                LaunchPresentationPolicy.shouldOpenSettings(isReopen: false, hasVisibleEntry: true),
                false
            )
        }
        TestCase.run("launch decision preserves menu bar preference") {
            let preferences = PopupWorkspacePreferences(menuBarIconEnabled: false)
            let original = preferences.menuBarIconEnabled

            _ = LaunchPresentationPolicy.shouldOpenSettings(
                isReopen: false,
                hasVisibleEntry: preferences.menuBarIconEnabled
            )

            TestCase.expectEqual(preferences.menuBarIconEnabled, original)
        }
    }
}
