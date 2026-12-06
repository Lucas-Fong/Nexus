import AppKit
import SwiftUI

struct CodexTranscriptSelection: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.isEditable = false
        editor.isSelectable = true
        editor.drawsBackground = false
        editor.font = .systemFont(ofSize: 12)
        editor.textContainerInset = NSSize(width: 4, height: 4)
        editor.string = text
        DispatchQueue.main.async { [weak editor] in
            guard let editor, let window = editor.window else { return }
            window.makeKey()
            window.makeFirstResponder(editor)
            editor.selectAll(nil)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView, editor.string != text else { return }
        let selectedAll = editor.selectedRange() == NSRange(location: 0, length: editor.string.utf16.count)
        editor.string = text
        if selectedAll { editor.selectAll(nil) }
    }
}
