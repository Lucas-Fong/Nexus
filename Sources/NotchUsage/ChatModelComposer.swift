import AppKit
import Carbon
import NotchUsageCore
import SwiftUI

struct ChatModelTurn: Identifiable, Sendable {
    let id = UUID()
    let prompt: String
    var attachmentNames: [String] = []
    var reply = ""
    var completed = false
}

@MainActor
final class ChatModelDispatchModel: ObservableObject {
    @Published var modelName: String? {
        didSet {
            if modelName != oldValue { draft = "" }
        }
    }
    @Published var draft = ""
    @Published var attachmentDraft = WorkspaceAttachmentDraft()
    @Published var isSending = false
    @Published var isStopping = false
    @Published var errorMessage: String?
    @Published var activityMessage: String?
    @Published var turns: [ChatModelTurn] = []

    var history: [ChatModelMessage] {
        turns.filter(\.completed).flatMap { turn in
            [.init(role: .user, content: turn.prompt), .init(role: .assistant, content: turn.reply)]
        }
    }
}

struct ChatModelComposer: View {
    @Environment(\.workspaceControlFill) private var workspaceControlFill
    @ObservedObject var model: ChatModelDispatchModel
    @FocusState.Binding var isFocused: Bool
    let onSend: (String) -> Bool
    let onStop: () -> Void
    let title: String
    let fontSize: WorkspaceFontSize
    let inputPlaceholder: String
    let unavailablePlaceholder: String

    private var trimmedDraft: String { model.draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { model.modelName != nil && !model.isSending && !trimmedDraft.isEmpty }

    var body: some View {
        HStack(spacing: 6) {
            TextField(
                "", text: $model.draft,
                prompt: isFocused ? nil : Text(model.modelName == nil ? unavailablePlaceholder : inputPlaceholder)
            )
                .textFieldStyle(.plain)
                .font(.system(size: fontSize.points(13)))
                .disabled(model.modelName == nil)
                .focused($isFocused)
                .onSubmit(send)
                .background {
                    ComposerReturnHandler(isFocused: $isFocused, submit: send)
                }
                .accessibilityLabel("给\(title)发消息")
            if model.isSending {
                Button(action: onStop) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.isStopping)
                .accessibilityLabel("停止\(title)回复")
                .help(model.isStopping ? "正在停止…" : "停止回复")
            } else {
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(canSend ? Color.white : Color.secondary)
                        .frame(width: 24, height: 24)
                        .background(canSend ? workspaceControlFill : Color.primary.opacity(0.05), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("发送给\(title)")
                .help("发送消息（回车）")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: NotchCardLayout.composerHeight)
        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func send() {
        guard canSend else { return }
        if onSend(trimmedDraft) { model.draft = "" }
    }
}

struct ComposerReturnHandler: NSViewRepresentable {
    let isFocused: FocusState<Bool>.Binding
    let submit: () -> Void

    final class Coordinator {
        var handler: ComposerReturnHandler
        var monitor: Any?

        init(_ handler: ComposerReturnHandler) {
            self.handler = handler
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
            [weak view, weak coordinator = context.coordinator] event in
            guard let coordinator, let window = view?.window, event.window === window,
                  coordinator.handler.isFocused.wrappedValue,
                  event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
                  !editor.hasMarkedText() else { return event }
            if !event.isARepeat { coordinator.handler.submit() }
            return nil
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.handler = self
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor {
            NSEvent.removeMonitor(monitor)
            coordinator.monitor = nil
        }
    }
}
