import AppKit

public enum CommandVPasteShortcut {
    public static func matches(characters: String?, modifiers: NSEvent.ModifierFlags) -> Bool {
        let independentModifiers = modifiers.intersection(.deviceIndependentFlagsMask)
        return independentModifiers == .command && characters?.lowercased() == "v"
    }
}
