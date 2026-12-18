import AppKit
import Carbon.HIToolbox
import SwiftUI
import NotchUsageCore

struct MeetingNotesShortcutRecorder: NSViewRepresentable {
    let label: String
    let shortcut: NotionMeetingNotesShortcut
    let onShortcutCaptured: (NotionMeetingNotesShortcut) -> Void

    func makeNSView(context: Context) -> MeetingNotesShortcutRecorderControl {
        let control = MeetingNotesShortcutRecorderControl()
        control.setAccessibilityLabel("\(label)的快捷键")
        control.displayedShortcut = shortcut
        bindCallback(to: control)
        return control
    }

    func updateNSView(_ nsView: MeetingNotesShortcutRecorderControl, context: Context) {
        nsView.displayedShortcut = shortcut
        bindCallback(to: nsView)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MeetingNotesShortcutRecorderControl,
                      context: Context) -> CGSize? {
        CGSize(width: min(proposal.width ?? 210, 210), height: 30)
    }

    private func bindCallback(to control: MeetingNotesShortcutRecorderControl) {
        control.onShortcutCaptured = { candidate in
            DispatchQueue.main.async {
                onShortcutCaptured(candidate)
            }
        }
    }
}

final class MeetingNotesShortcutRecorderControl: NSTextField {
    var onShortcutCaptured: ((NotionMeetingNotesShortcut) -> Void)?
    var displayedShortcut: NotionMeetingNotesShortcut = .default {
        didSet {
            setAccessibilityValue(displayedShortcut.displayName)
            updateDisplay()
        }
    }

    override func layout() {
        super.layout()
        updateDisplay()
    }

    private func updateDisplay() {
        let fullName = displayedShortcut.displayName
        let textFont = font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let width = (fullName as NSString).size(withAttributes: [.font: textFont]).width
        let value = width + 12 > bounds.width ? displayedShortcut.compactDisplayName : fullName
        if stringValue != value { stringValue = value }
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEditable = false
        isSelectable = false
        isBezeled = true
        focusRingType = .default
        alignment = .left
        lineBreakMode = .byTruncatingTail
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func mouseDown(with event: NSEvent) {
        guard window?.makeFirstResponder(self) == true else {
            NSSound.beep()
            return
        }
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        capture(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return false }
        capture(event)
        return true
    }

    private func capture(_ event: NSEvent) {
        let candidate = NotionMeetingNotesShortcut(event: event)
        guard candidate.isValid else {
            NSSound.beep()
            return
        }
        onShortcutCaptured?(candidate)
    }
}

extension NotionMeetingNotesShortcut {
    init(event: NSEvent) {
        var modifiers: UInt32 = 0
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }

        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers)
    }
}
