import AppKit
import Foundation
import NotchUsageCore

@MainActor
enum StatusItemTests {
    static func run() {
        TestCase.run("menu bar item restores visibility despite a saved hidden state") {
            let name = "nexus-test-\(UUID().uuidString)"
            let visibleKey = "NSStatusItem Visible \(name)"
            let visibleCCKey = "NSStatusItem VisibleCC \(name)"
            UserDefaults.standard.set(false, forKey: visibleKey)
            UserDefaults.standard.set(false, forKey: visibleCCKey)
            defer {
                UserDefaults.standard.removeObject(forKey: visibleKey)
                UserDefaults.standard.removeObject(forKey: visibleCCKey)
            }

            let item = StatusItemFactory.make(autosaveName: name)
            defer { NSStatusBar.system.removeStatusItem(item) }
            TestCase.expectEqual(item.isVisible, true)
            TestCase.expectEqual(item.button?.image?.isTemplate, true)
            TestCase.expectEqual(item.button?.image?.size, NSSize(width: 18, height: 18))
        }
    }
}
