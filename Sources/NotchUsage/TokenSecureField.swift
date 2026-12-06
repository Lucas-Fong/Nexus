import AppKit
import SwiftUI
import NotchUsageCore

struct TokenSecureField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var isEnabled = true

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> CommandVPasteSecureTextField {
        let field = CommandVPasteSecureTextField()
        field.delegate = context.coordinator
        field.stringValue = text
        field.placeholderString = placeholder
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.focusRingType = .default
        field.isEditable = true
        field.isSelectable = true
        field.isEnabled = isEnabled
        return field
    }

    func updateNSView(_ field: CommandVPasteSecureTextField, context: Context) {
        if field.stringValue != text {
            field.stringValue = text
        }
        field.placeholderString = placeholder
        field.isEnabled = isEnabled
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        private var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

final class CommandVPasteSecureTextField: NSSecureTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard CommandVPasteShortcut.matches(
            characters: event.charactersIgnoringModifiers,
            modifiers: event.modifierFlags
        ) else {
            return super.performKeyEquivalent(with: event)
        }
        let pasteAction = NSSelectorFromString("paste:")
        if let responder = window?.firstResponder,
           responder.tryToPerform(pasteAction, with: self) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
