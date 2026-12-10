import AppKit
import SwiftUI
import NotchUsageCore

enum QuickCaptureDestination: String, CaseIterable, Identifiable {
    case flomo = "Flomo"
    case notion = "Notion"
    case feishu = "飞书"

    static let preferenceKey = "quickCaptureDestination"

    var id: Self { self }

    static var preferred: Self {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .flomo
    }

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
    private let loadTargets: () -> [QuickCaptureDestination: String]
    private let saveNote: (QuickCaptureNote, QuickCaptureDestination) async throws -> QuickCaptureResult
    private let hover = HoverVisibilityMachine()

    @Published private(set) var isExpanded = false
    @Published private(set) var focusRequest: UUID?
    @Published var destination = QuickCaptureDestination.preferred {
        didSet {
            guard oldValue != destination else { return }
            UserDefaults.standard.set(destination.rawValue, forKey: QuickCaptureDestination.preferenceKey)
            notice = nil
            documentURL = nil
        }
    }
    @Published var draft = "" {
        didSet {
            if wasSaved {
                notice = nil
                documentURL = nil
                wasSaved = false
            }
        }
    }
    @Published var targets: [QuickCaptureDestination: String] = [:]
    @Published var isSaving = false
    @Published var notice: String?
    @Published var documentURL: URL?
    @Published var wasSaved = false

    init(
        loadTargets: @escaping () -> [QuickCaptureDestination: String],
        saveNote: @escaping (QuickCaptureNote, QuickCaptureDestination) async throws -> QuickCaptureResult
    ) {
        self.loadTargets = loadTargets
        self.saveNote = saveNote
        hover.onVisibilityChanged = { [weak self] isVisible in
            if isVisible { self?.expand(focusEditor: false) }
        }
    }

    var tooLong: Bool { draft.utf16.count > QuickCaptureNote.maximumLength }
    var hasNotice: Bool { notice != nil || tooLong }
    var canSave: Bool {
        !isSaving && targets[destination] != nil && !tooLong &&
            !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func rowHovered(_ hovering: Bool) {
        if hovering, !isExpanded {
            hover.send(.enteredTrigger)
        } else if !hovering {
            hover.dismiss()
        }
    }

    func expand(focusEditor: Bool) {
        hover.dismiss()
        targets = loadTargets()
        let preferred = QuickCaptureDestination.preferred
        if !isSaving, preferred != destination { destination = preferred }
        isExpanded = true
        if focusEditor { focusRequest = UUID() }
    }

    func collapse() {
        hover.dismiss()
        guard isExpanded else { return }
        isExpanded = false
        focusRequest = nil
    }

    func save() {
        let editor = NSApp.keyWindow?.firstResponder as? QuickCaptureTextView
        guard canSave, editor?.hasMarkedText() != true, let note = try? QuickCaptureNote(draft) else { return }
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
    let activateEditor: () -> Bool
    let onClose: () -> Void
    let onSettings: (PopupWorkspaceSettingsSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NotchCardLayout.composerSpacing) {
            ZStack(alignment: .topLeading) {
                QuickCaptureEditor(
                    text: $model.draft, isEditable: !model.isSaving, focusRequest: model.focusRequest,
                    activate: activateEditor, onSave: model.save, onClose: onClose
                )
                if model.draft.isEmpty {
                    Text("现在的想法是…")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: NotchCardLayout.quickCaptureEditorHeight)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(.quaternary)
                    .allowsHitTesting(false)
            }

            if model.hasNotice {
                let notice = model.tooLong ? "最多 \(QuickCaptureNote.maximumLength) 字符" : model.notice ?? ""
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(notice, systemImage: model.wasSaved ? "checkmark.circle" : "exclamationmark.circle")
                        .foregroundStyle(model.wasSaved ? Color.secondary : Color.orange)
                        .lineLimit(3)
                        .help(notice)
                    if let url = model.documentURL {
                        Link("打开", destination: url)
                            .accessibilityLabel("打开已创建的文档")
                            .fixedSize()
                    }
                }
                .font(.caption)
                .frame(height: NotchCardLayout.quickCaptureNoticeHeight, alignment: .leading)
            }

            HStack(spacing: 10) {
                Picker("保存到", selection: $model.destination) {
                    ForEach(QuickCaptureDestination.allCases) { destination in
                        Text(destination.rawValue).tag(destination)
                    }
                }
                .fixedSize()
                .disabled(model.isSaving)

                if let target = model.targets[model.destination] {
                    Text(target)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(target)
                } else {
                    Button("去配置") { onSettings(model.destination.settings) }
                        .buttonStyle(.link)
                }
                Spacer(minLength: 4)
                Button(action: model.save) {
                    if model.isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("保存", systemImage: "paperplane")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canSave)
                .help("保存到 \(model.destination.rawValue)（⌘↩）")
                .accessibilityLabel(model.isSaving ? "正在保存" : "保存")
            }
            .frame(height: NotchCardLayout.quickCaptureToolbarHeight)
        }
    }
}

private struct QuickCaptureEditor: NSViewRepresentable {
    @Binding var text: String
    let isEditable: Bool
    let focusRequest: UUID?
    let activate: () -> Bool
    let onSave: () -> Void
    let onClose: () -> Void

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
        editor.font = .systemFont(ofSize: 15)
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
        editor.onClose = onClose
        editor.isEditable = isEditable
        if !editor.hasMarkedText(), editor.string != text { editor.string = text }
        guard context.coordinator.focusRequest != focusRequest else { return }
        context.coordinator.focusRequest = focusRequest
        guard focusRequest != nil else { return }
        DispatchQueue.main.async { [weak editor] in
            guard let editor, let window = editor.window, window.isKeyWindow else { return }
            window.makeFirstResponder(editor)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var focusRequest: UUID?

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

    override func mouseDown(with event: NSEvent) {
        guard activate?() != false else { return }
        super.mouseDown(with: event)
    }

    func handleQuickCaptureKey(_ event: NSEvent) -> Bool {
        guard !hasMarkedText() else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers
        if modifiers == .command, key == "\r" || key == "\u{3}" {
            onSave?()
            return true
        }
        if modifiers.isEmpty, key == "\u{1B}" {
            onClose?()
            return true
        }
        return false
    }

    override func keyDown(with event: NSEvent) {
        if !handleQuickCaptureKey(event) { super.keyDown(with: event) }
    }
}
