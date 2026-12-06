import AppKit
import NotchUsageCore

@MainActor
enum PasteShortcutTests {
    static func run() {
        TestCase.run("Command V shortcut is recognized for a secure token field") {
            TestCase.expectEqual(
                CommandVPasteShortcut.matches(characters: "v", modifiers: [.command]),
                true
            )
            TestCase.expectEqual(
                CommandVPasteShortcut.matches(characters: "x", modifiers: [.command]),
                false
            )
        }
    }
}
