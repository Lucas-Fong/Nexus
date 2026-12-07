import AppKit

final class WorkspaceAttachmentFieldEditor: NSTextView {
    var canPasteAttachments: () -> Bool = { false }
    var attachFiles: ([URL]) -> Void = { _ in }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        let types = super.readablePasteboardTypes
        return canPasteAttachments() && !types.contains(.fileURL) ? [.fileURL] + types : types
    }

    override func readSelection(from pasteboard: NSPasteboard) -> Bool {
        pasteAttachmentFiles(from: pasteboard) || super.readSelection(from: pasteboard)
    }

    override func paste(_ sender: Any?) {
        if !pasteAttachmentFiles(from: .general) { super.paste(sender) }
    }

    private func pasteAttachmentFiles(from pasteboard: NSPasteboard) -> Bool {
        guard isEditable, canPasteAttachments(),
              let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !files.isEmpty else { return false }
        attachFiles(files)
        return true
    }
}
