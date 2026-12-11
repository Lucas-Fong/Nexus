import AppKit
import SwiftUI

struct WorkspaceChatTextField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let title: String
    let placeholder: String
    let isEnabled: Bool
    let fontSize: CGFloat
    let textColor: NSColor
    let attachFiles: ([URL]) -> Void
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(input: self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(frame: .zero)
        let cell = WorkspaceChatMessageFieldCell(textCell: text)
        cell.usesSingleLineMode = true
        cell.isScrollable = true
        field.cell = cell
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.isEditable = true
        field.isSelectable = true
        field.focusRingType = .none
        field.placeholderString = "给 Codex 发消息…"
        field.delegate = context.coordinator
        field.setAccessibilityLabel("给\(title)发消息")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        let requestedFocusChange = coordinator.requestedFocus != isFocused
        coordinator.input = self
        coordinator.requestedFocus = isFocused
        (field.cell as? WorkspaceChatMessageFieldCell)?.editor.attachFiles = attachFiles
        field.isEnabled = isEnabled
        if field.placeholderString != placeholder { field.placeholderString = placeholder }
        let font = NSFont.systemFont(ofSize: fontSize)
        if field.font != font { field.font = font }
        if field.textColor != textColor { field.textColor = textColor }

        let editor = field.currentEditor() as? NSTextView
        if editor?.hasMarkedText() != true, field.stringValue != text { field.stringValue = text }
        if editor?.hasMarkedText() == false, editor?.string != text { editor?.string = text }

        guard requestedFocusChange else { return }
        DispatchQueue.main.async { [weak field, weak coordinator] in
            guard let field, let coordinator, let window = field.window, window.isKeyWindow else { return }
            if coordinator.input.isFocused, field.currentEditor() == nil {
                window.makeFirstResponder(field)
            } else if !coordinator.input.isFocused, field.currentEditor() != nil {
                window.makeFirstResponder(nil)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var input: WorkspaceChatTextField
        var requestedFocus = false

        init(input: WorkspaceChatTextField) { self.input = input }

        func controlTextDidBeginEditing(_ notification: Notification) {
            input.isFocused = true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            input.isFocused = false
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            input.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
            input.text = textView.string
            input.submit()
            return true
        }
    }
}

private final class WorkspaceChatMessageFieldCell: NSTextFieldCell {
    let editor: WorkspaceAttachmentFieldEditor = {
        let editor = WorkspaceAttachmentFieldEditor(frame: .zero)
        editor.isFieldEditor = true
        editor.allowsUndo = true
        editor.canPasteAttachments = { true }
        return editor
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }
}
