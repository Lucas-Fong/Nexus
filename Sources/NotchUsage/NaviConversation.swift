import AppKit
import SwiftUI
import NotchUsageCore

@MainActor
final class NaviConversation: ObservableObject {
    let model = ChatModelDispatchModel()
    @Published private(set) var availability = NaviDesktopBridge.availability()
    private let desktop = NaviDesktopBridge()
    private var anchor: NaviDesktopBridge.Anchor?
    private var task: Task<Void, Never>?
    private var needsSendReview = false

    init() {
        model.modelName = "Navi"
    }

    func refreshAvailability() {
        let current = NaviDesktopBridge.availability()
        guard availability != current else { return }
        availability = current
        if !model.isSending, !needsSendReview { model.errorMessage = nil }
    }

    func send(_ prompt: String, attachments: [URL]) -> Bool {
        refreshAvailability()
        guard availability == .ready else { return false }
        guard !model.isSending, !needsSendReview else { return false }

        model.errorMessage = nil
        model.activityMessage = "正在发送给 Navi…"
        model.isSending = true
        model.turns.append(ChatModelTurn(prompt: prompt, attachmentNames: attachments.map(\.lastPathComponent)))
        task = Task {
            var confirmed = false
            defer {
                model.isSending = false
                model.isStopping = false
                model.activityMessage = nil
                task = nil
            }

            do {
                let turn = try await desktop.send(prompt, attachments: attachments, after: anchor)
                anchor = turn
                confirmed = true
                try await follow(turn)
            } catch {
                model.errorMessage = error.localizedDescription
                if !confirmed {
                    if case NaviDesktopError.notConfirmed = error {
                        needsSendReview = true
                    } else {
                        model.turns.removeLast()
                    }
                    if model.draft.isEmpty { model.draft = prompt }
                    model.attachmentDraft.restore(attachments)
                }
            }
        }
        return true
    }

    func checkDesktopConversation() async throws {
        guard let anchor else { return }
        _ = try await desktop.snapshot(for: anchor)
    }

    func stop() {
        guard model.isSending else { return }
        model.isStopping = true
        model.activityMessage = "正在停止 Navi…"
    }

    func newConversation() {
        guard !model.isSending else { return }
        anchor = nil
        needsSendReview = false
        model.turns = []
        model.errorMessage = nil
        model.activityMessage = nil
    }

    private func follow(_ turn: NaviDesktopBridge.Anchor) async throws {
        let clock = ContinuousClock()
        let startedAt = clock.now
        var wait = NaviDesktopReplyWait()
        var stopSentAt: ContinuousClock.Instant?
        let position = model.turns.count - 1
        while !Task.isCancelled {
            let snapshot: NaviDesktopTranscript?
            do {
                snapshot = try await desktop.snapshot(for: turn)
            } catch NaviDesktopError.noChat {
                // The WebView can briefly replace its accessibility tree while rendering.
                snapshot = nil
            }

            let state = wait.observe(snapshot, elapsed: clock.now - startedAt)
            if let reply = snapshot?.turns.last?.reply, !reply.isEmpty, model.turns[position].reply != reply {
                model.turns[position].reply = reply
            }
            if state == .finished {
                model.turns[position].completed = true
                return
            }

            if model.isStopping, stopSentAt == nil, snapshot?.isGenerating == true {
                do {
                    try await desktop.stop(turn)
                    stopSentAt = clock.now
                } catch {
                    model.isStopping = false
                    model.errorMessage = error.localizedDescription
                }
            }
            if let stopSentAt, clock.now - stopSentAt > .seconds(10) {
                throw NaviReplyError.stopUnconfirmed
            }
            if state == .timedOut { throw NaviReplyError.timedOut }

            let waitingLonger = state == .waitingLonger
            if !model.isStopping {
                let message = waitingLonger
                    ? "Navi 处理耗时较长，仍在同步回复…"
                    : snapshot?.activity ?? "Navi 正在回复…"
                if model.activityMessage != message { model.activityMessage = message }
            }
            try await Task.sleep(for: waitingLonger ? .seconds(1) : .milliseconds(250))
        }
    }

    private enum NaviReplyError: LocalizedError {
        case timedOut, stopUnconfirmed

        var errorDescription: String? {
            switch self {
            case .timedOut: "长时间未读到 Navi 回复。请查看 Navi 当前会话"
            case .stopUnconfirmed: "Navi 尚未确认停止。请查看 Navi 当前会话"
            }
        }
    }
}

struct NaviSettingsView: View {
    let preferences: PopupWorkspacePreferences
    let onChange: (Bool) -> Void
    let openPermissions: () -> Void
    @State private var availability = NaviDesktopBridge.availability()
    @State private var connectionResult: String?
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("在刘海浮层显示 Navi", isOn: Binding(get: { preferences.naviComposerEnabled }, set: { onChange($0) }))
            Text(availability.message ?? "通过本机已登录的 Navi 收发消息。")
                .foregroundStyle(.secondary)
            if preferences.naviComposerEnabled && !preferences.visibleConversationSources.contains(.navi) {
                Text("在「显示 → 应用顺序」中将 Navi 移到前面。")
                    .foregroundStyle(.secondary)
            }
            if availability == .authorizationRequired {
                Button("打开应用权限", action: openPermissions)
            }
            Button(checking ? "正在检查连接…" : "检查连接") {
                Task { await checkConnection() }
            }
            .disabled(checking)
            if let connectionResult {
                Text(connectionResult)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("nexus-navi-connection-result")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let current = NaviDesktopBridge.availability()
            if current != availability {
                availability = current
                connectionResult = nil
            }
        }
    }

    private func checkConnection() async {
        availability = NaviDesktopBridge.availability()
        guard availability == .ready else {
            connectionResult = availability.message
            return
        }
        checking = true
        defer { checking = false }
        do {
            try await NaviDesktopBridge().checkConnection()
            connectionResult = "已连接本机 Navi，聊天输入框可用。"
        } catch {
            connectionResult = error.localizedDescription
        }
    }
}
