import AppKit
import SwiftUI
import NotchUsageCore
import UniformTypeIdentifiers

enum QuickCaptureDestination: String, CaseIterable, Identifiable {
    case flomo = "Flomo"
    case notion = "Notion"
    case feishu = "飞书"

    static let preferenceKey = "quickCaptureDestination"

    var id: Self { self }

    var settings: PopupWorkspaceSettingsSection {
        switch self {
        case .flomo: .flomo
        case .notion: .notion
        case .feishu: .feishu
        }
    }
}

enum QuickCaptureResult {
    case saved(URL?)
    case incomplete(URL, String)
}

@MainActor
final class QuickCaptureModel: ObservableObject {
    private let defaults: UserDefaults
    private let loadTargets: () -> [QuickCaptureDestination: String]
    private let saveNote: (QuickCaptureNote, QuickCaptureDestination) async throws -> QuickCaptureResult
    private let hover = HoverVisibilityMachine()
    private var pointerAtManualCollapse: CGPoint?

    @Published private(set) var isExpanded = false
    @Published private(set) var focusRequest: UUID?
    @Published private(set) var destination: QuickCaptureDestination
    @Published private(set) var images: [QuickCaptureImage] = []
    @Published var draft = "" {
        didSet {
            if wasSaved {
                notice = nil
                documentURL = nil
                wasSaved = false
            }
        }
    }
    @Published private(set) var targets: [QuickCaptureDestination: String] = [:]
    @Published var isSaving = false
    @Published var notice: String?
    @Published var documentURL: URL?
    @Published var wasSaved = false

    init(
        defaults: UserDefaults = .standard,
        loadTargets: @escaping () -> [QuickCaptureDestination: String],
        activateFromHover: @escaping () -> Bool,
        saveNote: @escaping (QuickCaptureNote, QuickCaptureDestination) async throws -> QuickCaptureResult
    ) {
        self.defaults = defaults
        self.loadTargets = loadTargets
        self.saveNote = saveNote
        destination = defaults.string(forKey: QuickCaptureDestination.preferenceKey)
            .flatMap(QuickCaptureDestination.init(rawValue:)) ?? .flomo
        hover.onVisibilityChanged = { [weak self] isVisible in
            guard isVisible, let self, !self.isExpanded, activateFromHover() else { return }
            self.expand()
        }
    }

    var tooLong: Bool { draft.utf16.count > QuickCaptureNote.maximumLength }
    var imageDestinationUnsupported: Bool { destination == .flomo && !images.isEmpty }
    var saveConfirmation: String? { wasSaved ? notice : nil }
    var warning: String? {
        if tooLong { return "最多 \(QuickCaptureNote.maximumLength) 字符" }
        if imageDestinationUnsupported { return FlomoQuickCaptureError.imagesUnsupported.errorDescription }
        return wasSaved ? nil : notice
    }
    var hasConfiguredDestination: Bool { targets[destination] != nil }
    var canSave: Bool {
        !isSaving && hasConfiguredDestination && !tooLong && !imageDestinationUnsupported &&
            (!images.isEmpty || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func rowHovered(_ hovering: Bool) {
        if hovering {
            hover.send(.enteredTrigger)
        } else if pointerAtManualCollapse != NSEvent.mouseLocation {
            // Resizing the panel may report an exit even when the mouse has not moved.
            pointerAtManualCollapse = nil
            hover.send(.exitedTrigger)
        }
    }

    func setDestination(_ destination: QuickCaptureDestination) {
        guard self.destination != destination else { return }
        defaults.set(destination.rawValue, forKey: QuickCaptureDestination.preferenceKey)
        self.destination = destination
        notice = nil
        documentURL = nil
        wasSaved = false
    }

    func refreshTargets() {
        targets = loadTargets()
    }

    func expand() {
        hover.dismiss(suppressingTriggerUntilExit: true)
        refreshTargets()
        isExpanded = true
        focusRequest = UUID()
    }

    func collapse(suppressHover: Bool = true) {
        pointerAtManualCollapse = suppressHover ? NSEvent.mouseLocation : nil
        hover.dismiss(suppressingTriggerUntilExit: suppressHover)
        guard isExpanded else { return }
        isExpanded = false
        focusRequest = nil
    }

    func pasteImages(from pasteboard: NSPasteboard) -> Bool {
        guard !isSaving else { return false }
        let imageTypes = [UTType.png, .jpeg, .gif, .webP, .tiff].map { NSPasteboard.PasteboardType($0.identifier) }
        var handled = false
        var issue: String?
        var added: [QuickCaptureImage] = []
        for item in pasteboard.pasteboardItems ?? [] {
            let fileURL = item.string(forType: .fileURL).flatMap(URL.init(string:))
            let imageType = imageTypes.first(where: item.types.contains)
            guard fileURL?.isFileURL == true || imageType != nil else { continue }
            handled = true
            guard images.count + added.count < QuickCaptureNote.maximumImages else {
                issue = "一条速记最多添加 \(QuickCaptureNote.maximumImages) 张图片。"
                break
            }
            do {
                if let fileURL, fileURL.isFileURL {
                    added.append(try QuickCaptureImage(contentsOf: fileURL))
                } else if let imageType, let data = item.data(forType: imageType) {
                    added.append(try QuickCaptureImage(data: data))
                } else {
                    issue = "未能读取剪贴板里的图片。"
                }
            } catch let error as QuickCaptureImage.ValidationError {
                issue = error.errorDescription
            } catch {
                issue = "未能读取剪贴板里的图片。"
            }
        }
        if handled {
            if wasSaved { documentURL = nil }
            wasSaved = false
            notice = issue
            images.append(contentsOf: added)
        }
        return handled
    }

    func removeImage(_ id: UUID) {
        guard !isSaving else { return }
        images.removeAll { $0.id == id }
        if documentURL == nil { notice = nil }
    }

    func save() {
        let editor = NSApp.keyWindow?.firstResponder as? QuickCaptureTextView
        guard !isSaving, !imageDestinationUnsupported, editor?.hasMarkedText() != true,
              let note = try? QuickCaptureNote(draft, images: images) else { return }
        refreshTargets()
        guard hasConfiguredDestination else { return }
        let destination = self.destination
        isSaving = true
        notice = nil
        documentURL = nil
        wasSaved = false
        Task { @MainActor in
            defer { isSaving = false }
            do {
                switch try await saveNote(note, destination) {
                case let .saved(url):
                    draft = ""
                    images = []
                    notice = "已保存至 \(destination.rawValue)"
                    documentURL = url
                    wasSaved = true
                case let .incomplete(url, detail):
                    notice = detail
                    documentURL = url
                }
            } catch {
                if error is URLError || error as? FeishuError == .invalidResponse {
                    notice = "保存状态未确认。请先检查 \(destination.rawValue) 再重试。"
                } else {
                    notice = (error as? LocalizedError)?.errorDescription
                        ?? "保存状态未确认。请先检查 \(destination.rawValue) 再重试。"
                }
            }
        }
    }
}

struct QuickCaptureComposer: View {
    @ObservedObject var model: QuickCaptureModel
    let saveShortcut: NotionMeetingNotesShortcut
    let activateEditor: () -> Bool
    let onClose: () -> Void
    let onSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NotchCardLayout.composerSpacing) {
            QuickCaptureEditor(
                text: $model.draft, isEditable: !model.isSaving, focusRequest: model.focusRequest,
                saveShortcut: saveShortcut, activate: activateEditor, onSave: model.save, onClose: onClose,
                onPasteImages: model.pasteImages(from:)
            )
            .frame(height: NotchCardLayout.quickCaptureEditorHeight)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(.quaternary)
                    .allowsHitTesting(false)
            }

            if let warning = model.warning {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(warning, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                        .help(warning)
                    documentLink
                }
                .font(.caption)
                .frame(height: NotchCardLayout.quickCaptureWarningHeight, alignment: .leading)
            }

            HStack(spacing: 8) {
                destinationMenu
                if let confirmation = model.saveConfirmation {
                    HStack(spacing: 8) {
                        Label(confirmation, systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(confirmation)
                        documentLink
                    }
                    .font(.caption)
                } else if !model.images.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(Array(model.images.enumerated()), id: \.element.id) { index, image in
                                imageThumbnail(image, number: index + 1)
                            }
                        }
                    }
                    .accessibilityLabel("图片附件")
                }
                if model.images.isEmpty { Spacer(minLength: 0) }
                Button(action: model.save) {
                    if model.isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("保存", systemImage: "paperplane")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canSave)
                .help("保存到 \(model.destination.rawValue)（\(saveShortcut.compactDisplayName)）")
                .accessibilityLabel(model.isSaving ? "正在保存" : "保存")
            }
            .frame(height: NotchCardLayout.quickCaptureToolbarHeight)
        }
    }

    private var destinationMenu: some View {
        Menu {
            Picker("保存去向", selection: Binding(
                get: { model.destination },
                set: { model.setDestination($0) }
            )) {
                ForEach(QuickCaptureDestination.allCases) { destination in
                    let suffix = model.targets[destination] == nil ? " · 未配置" : ""
                    Text(destination.rawValue + suffix).tag(destination)
                }
            }
            .pickerStyle(.inline)
            if !model.hasConfiguredDestination {
                Divider()
                Button("打开速记设置…", action: onSettings)
            }
        } label: {
            Text(model.hasConfiguredDestination
                ? "保存到 \(model.destination.rawValue)"
                : "\(model.destination.rawValue) 未配置")
                .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(model.isSaving)
        .accessibilityIdentifier("quick-capture-destination")
        .help(model.targets[model.destination] ?? "选择保存去向")
    }

    @ViewBuilder
    private var documentLink: some View {
        if let url = model.documentURL {
            Link("打开", destination: url)
                .accessibilityLabel("打开已创建的文档")
                .fixedSize()
        }
    }

    private func imageThumbnail(_ image: QuickCaptureImage, number: Int) -> some View {
        HStack(spacing: 4) {
            if let preview = NSImage(data: image.data) {
                Image(nsImage: preview)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 25, height: 22)
                    .clipShape(.rect(cornerRadius: 3))
                    .accessibilityLabel("图片 \(number)")
            }
            Button {
                model.removeImage(image.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 15, height: NotchCardLayout.quickCaptureToolbarHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isSaving)
            .help("移除图片 \(number)")
            .accessibilityLabel("移除图片 \(number)")
        }
        .padding(.horizontal, 3)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 5))
    }
}

private struct QuickCaptureEditor: NSViewRepresentable {
    @Binding var text: String
    let isEditable: Bool
    let focusRequest: UUID?
    let saveShortcut: NotionMeetingNotesShortcut
    let activate: () -> Bool
    let onSave: () -> Void
    let onClose: () -> Void
    let onPasteImages: (NSPasteboard) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = QuickCaptureTextView.scrollableTextView()
        scrollView.drawsBackground = false
        guard let editor = scrollView.documentView as? QuickCaptureTextView else { return scrollView }
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.font = .systemFont(ofSize: 13)
        editor.textContainerInset = NSSize(width: 12, height: 10)
        editor.textContainer?.lineFragmentPadding = 0
        editor.setAccessibilityLabel("记录正文")
        editor.delegate = context.coordinator
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let editor = scrollView.documentView as? QuickCaptureTextView else { return }
        editor.activate = activate
        editor.onSave = onSave
        editor.saveShortcut = saveShortcut
        editor.onClose = onClose
        editor.onPasteImages = onPasteImages
        editor.isEditable = isEditable
        if !editor.hasMarkedText(), editor.string != text { editor.string = text }
        editor.requestFocus(focusRequest)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView, !editor.hasMarkedText() else { return }
            text.wrappedValue = editor.string
        }
    }
}

@MainActor
final class QuickCaptureTextView: NSTextView {
    var activate: (() -> Bool)?
    var onSave: (() -> Void)?
    var onClose: (() -> Void)?
    var onPasteImages: ((NSPasteboard) -> Bool)?
    var saveShortcut = NotionMeetingNotesShortcut.quickCaptureSaveDefault
    private var requestedFocus: UUID?
    private var appliedFocus: UUID?

    func requestFocus(_ request: UUID?) {
        guard requestedFocus != request else { return }
        requestedFocus = request
        applyPendingFocus()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
        }
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            NotificationCenter.default.addObserver(
                self, selector: #selector(windowBecameKey(_:)), name: NSWindow.didBecomeKeyNotification, object: newWindow
            )
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyPendingFocus()
    }

    @objc private func windowBecameKey(_ notification: Notification) {
        applyPendingFocus()
    }

    private func applyPendingFocus() {
        guard let request = requestedFocus, request != appliedFocus else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, requestedFocus == request, appliedFocus != request,
                  let window, window.isKeyWindow, window.makeFirstResponder(self) else { return }
            appliedFocus = request
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText(), let font else { return }
        NSAttributedString(string: "现在的想法是…", attributes: [
            .font: font, .foregroundColor: NSColor.placeholderTextColor
        ]).draw(at: textContainerOrigin)
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        needsDisplay = true
    }

    override func unmarkText() {
        super.unmarkText()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard activate?() != false else { return }
        super.mouseDown(with: event)
    }

    func handleQuickCaptureKey(_ event: NSEvent) -> Bool {
        guard !hasMarkedText() else { return false }
        let candidate = NotionMeetingNotesShortcut(event: event)
        if saveShortcut.matchesKeyPress(keyCode: candidate.keyCode, modifiers: candidate.modifiers) {
            if !event.isARepeat { onSave?() }
            return true
        }
        if candidate.modifiers == 0, event.charactersIgnoringModifiers == "\u{1B}" {
            onClose?()
            return true
        }
        return false
    }

    override func keyDown(with event: NSEvent) {
        if !handleQuickCaptureKey(event) { super.keyDown(with: event) }
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        if !hasMarkedText(), onPasteImages?(.general) == true { return }
        super.paste(sender)
    }
}
