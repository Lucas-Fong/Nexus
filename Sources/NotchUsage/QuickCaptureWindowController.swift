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
private final class QuickCaptureModel: ObservableObject {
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

    var tooLong: Bool { draft.utf16.count > QuickCaptureNote.maximumLength }
    var canSave: Bool {
        !isSaving && targets[destination] != nil && !tooLong &&
            !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

@MainActor
final class QuickCaptureWindowController: NSWindowController, NSWindowDelegate {
    private let model = QuickCaptureModel()
    private let loadTargets: () -> [QuickCaptureDestination: String]
    private let saveNote: (QuickCaptureNote, QuickCaptureDestination) async throws -> QuickCaptureResult
    private weak var editor: NSTextView?

    init(
        loadTargets: @escaping () -> [QuickCaptureDestination: String],
        openSettings: @escaping (PopupWorkspaceSettingsSection) -> Void,
        saveNote: @escaping (QuickCaptureNote, QuickCaptureDestination) async throws -> QuickCaptureResult
    ) {
        self.loadTargets = loadTargets
        self.saveNote = saveNote
        let panel = QuickCapturePanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 326),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false
        )
        panel.title = "速记"
        panel.contentMinSize = NSSize(width: 420, height: 280)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: panel)
        panel.delegate = self
        panel.onSave = { [weak self] in self?.save() }
        panel.contentView = NSHostingView(rootView: QuickCaptureView(
            model: model,
            onEditorCreated: { [weak self] editor in
                self?.editor = editor
                self?.window?.initialFirstResponder = editor
                DispatchQueue.main.async { [weak self] in self?.focusEditor() }
            },
            onSettings: { [weak self] destination in
                self?.close()
                openSettings(destination.settings)
            },
            onSave: { [weak self] in self?.save() }
        ))
        panel.center()
    }

    required init?(coder: NSCoder) { nil }

    func show(appearance: WorkspaceAppearance) {
        guard let window else { return }
        WorkspaceAppearanceApplier.apply(appearance, to: window)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        focusEditor()
    }

    private func focusEditor() {
        guard let window, window.isKeyWindow, let editor, editor.window === window else { return }
        window.makeFirstResponder(editor)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.targets = loadTargets()
        let preferred = QuickCaptureDestination.preferred
        if !model.isSaving, preferred != model.destination {
            model.destination = preferred
        }
    }

    private func save() {
        guard model.canSave, editor?.hasMarkedText() != true,
              let note = try? QuickCaptureNote(model.draft) else { return }
        let destination = model.destination
        model.isSaving = true
        model.notice = nil
        model.documentURL = nil
        model.wasSaved = false
        Task { @MainActor in
            defer { model.isSaving = false }
            do {
                switch try await saveNote(note, destination) {
                case let .saved(url):
                    model.draft = ""
                    model.notice = "已保存至 \(destination.rawValue)"
                    model.documentURL = url
                    model.wasSaved = true
                case let .incomplete(url, detail):
                    model.notice = detail
                    model.documentURL = url
                }
            } catch {
                if error is URLError || error as? FeishuError == .invalidResponse {
                    model.notice = "保存状态未确认。请先检查 \(destination.rawValue) 再重试。"
                } else {
                    model.notice = (error as? LocalizedError)?.errorDescription
                        ?? "保存状态未确认。请先检查 \(destination.rawValue) 再重试。"
                }
            }
        }
    }
}

private final class QuickCapturePanel: NSPanel {
    var onSave: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let composing = (firstResponder as? NSTextView)?.hasMarkedText() == true
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if !composing, modifiers == .command,
           event.charactersIgnoringModifiers == "\r" || event.charactersIgnoringModifiers == "\u{3}" {
            onSave?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }
}

private struct QuickCaptureView: View {
    @ObservedObject var model: QuickCaptureModel
    let onEditorCreated: (NSTextView) -> Void
    let onSettings: (QuickCaptureDestination) -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                QuickCaptureEditor(text: $model.draft, isEditable: !model.isSaving, onCreated: onEditorCreated)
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
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(.quaternary)
                    .allowsHitTesting(false)
            }

            if let notice = model.notice {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(notice, systemImage: model.wasSaved ? "checkmark.circle" : "exclamationmark.circle")
                        .foregroundStyle(model.wasSaved ? Color.secondary : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    if let url = model.documentURL {
                        Link("打开", destination: url)
                            .accessibilityLabel("打开已创建的文档")
                            .fixedSize()
                    }
                }
                .font(.callout)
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
                    Button("去配置") { onSettings(model.destination) }
                        .buttonStyle(.link)
                }
                Spacer(minLength: 4)
                if model.tooLong {
                    Text("最多 \(QuickCaptureNote.maximumLength) 字符")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Button(action: onSave) {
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
        }
        .padding(14)
    }
}

private struct QuickCaptureEditor: NSViewRepresentable {
    @Binding var text: String
    let isEditable: Bool
    let onCreated: (NSTextView) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        guard let editor = scrollView.documentView as? NSTextView else { return scrollView }
        editor.drawsBackground = false
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.font = .systemFont(ofSize: 15)
        editor.textContainerInset = NSSize(width: 12, height: 10)
        editor.textContainer?.lineFragmentPadding = 0
        editor.setAccessibilityLabel("记录正文")
        editor.delegate = context.coordinator
        onCreated(editor)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let editor = scrollView.documentView as? NSTextView else { return }
        editor.isEditable = isEditable
        if !editor.hasMarkedText(), editor.string != text { editor.string = text }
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
