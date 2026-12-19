import AppKit
import SwiftUI
import NotchUsageCore

@MainActor
final class NaviConversation: ObservableObject {
    let model = ChatModelDispatchModel()
    @Published private(set) var availability: NaviDesktopAvailability = .unchecked
    @Published private(set) var isRefreshingReply = false
    @Published private var anchor: NaviDesktopBridge.Anchor?
    private let desktop = NaviDesktopBridge()
    private var task: Task<Void, Never>?
    private var pollDelay: Task<Void, Never>?
    private var needsSendReview = false

    var canRefreshReply: Bool {
        !isRefreshingReply && !needsSendReview && anchor?.count == model.turns.count
    }

    init() {
        model.modelName = "Navi"
        if NexusEdition.current == .local { refreshAvailability() }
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
        guard !model.isSending, !isRefreshingReply, !needsSendReview else { return false }

        model.errorMessage = nil
        model.activityMessage = "正在发送给 Navi…"
        model.isSending = true
        let pendingTurn = ChatModelTurn(prompt: prompt, attachmentNames: attachments.map(\.lastPathComponent))
        task = Task {
            var confirmed = false
            defer {
                model.isSending = false
                model.isStopping = false
                isRefreshingReply = false
                model.activityMessage = nil
                task = nil
            }

            do {
                if let anchor {
                    sync(try await desktop.snapshot(for: anchor))
                }
                model.turns.append(pendingTurn)
                let turn = try await desktop.send(prompt, attachments: attachments, after: anchor)
                anchor = turn
                confirmed = true
                try await follow(turn)
            } catch {
                model.errorMessage = error.localizedDescription
                if !confirmed {
                    if case NaviDesktopError.notConfirmed = error {
                        needsSendReview = true
                    } else if model.turns.last?.id == pendingTurn.id {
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

    func refreshReply() {
        guard canRefreshReply, let anchor, let id = model.turns.last?.id else { return }
        isRefreshingReply = true
        if model.isSending {
            pollDelay?.cancel()
            return
        }

        model.errorMessage = nil
        model.activityMessage = "正在刷新 Navi 回复…"
        Task {
            defer { isRefreshingReply = false }
            do {
                let snapshot = try await desktop.snapshot(for: anchor)
                guard model.turns.last?.id == id else { return }
                sync(snapshot)
                let reply = snapshot.turns.last?.reply
                if snapshot.isGenerating {
                    model.activityMessage = "Navi 仍在回复，可稍后再刷新"
                } else {
                    model.activityMessage = reply?.isEmpty == false ? "已刷新 Navi 回复" : "暂未读到 Navi 回复，可稍后再刷新"
                }
            } catch {
                guard model.turns.last?.id == id else { return }
                model.activityMessage = nil
                model.errorMessage = error.localizedDescription
            }
        }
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
        while !Task.isCancelled {
            let snapshot: NaviDesktopTranscript?
            do {
                snapshot = try await desktop.snapshot(for: anchor ?? turn)
            } catch NaviDesktopError.noChat {
                // The WebView can briefly replace its accessibility tree while rendering.
                snapshot = nil
            }

            let state = wait.observe(snapshot, elapsed: clock.now - startedAt)
            if let snapshot { sync(snapshot) }
            if isRefreshingReply { isRefreshingReply = false }
            if state == .finished { return }

            if model.isStopping, stopSentAt == nil, snapshot?.isGenerating == true {
                do {
                    try await desktop.stop(anchor ?? turn)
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
            if isRefreshingReply { continue }
            let delay = Task<Void, Never> {
                try? await Task.sleep(for: waitingLonger ? .seconds(1) : .milliseconds(250))
            }
            pollDelay = delay
            await withTaskCancellationHandler {
                await delay.value
            } onCancel: {
                delay.cancel()
            }
            pollDelay = nil
        }
    }

    private func sync(_ snapshot: NaviDesktopTranscript) {
        guard let observed = snapshot.anchor else { return }
        var turns = model.turns
        var changed = false
        for (index, remote) in snapshot.turns.enumerated() {
            let completed = !remote.reply.isEmpty && (!snapshot.isGenerating || index < observed.count - 1)
            if index >= turns.count {
                turns.append(ChatModelTurn(prompt: remote.prompt, reply: remote.reply, completed: completed))
                changed = true
            } else if !remote.reply.isEmpty, !turns[index].completed || completed,
                      turns[index].reply != remote.reply || turns[index].completed != completed {
                turns[index].reply = remote.reply
                turns[index].completed = completed
                changed = true
            }
        }
        if changed { model.turns = turns }
        if anchor != observed { anchor = observed }
    }

    private enum NaviReplyError: LocalizedError {
        case timedOut, stopUnconfirmed

        var errorDescription: String? {
            switch self {
            case .timedOut: "长时间未读到 Navi 回复，可点击「刷新回复」再试"
            case .stopUnconfirmed: "Navi 尚未确认停止。请查看 Navi 当前会话"
            }
        }
    }
}

struct NaviSettingsView: View {
    let preferences: PopupWorkspacePreferences
    let onChange: (Bool) -> Void
    let openPermissions: () -> Void
    @State private var availability: NaviDesktopAvailability = .unchecked
    @State private var check: NaviConnectionCheck = .unchecked

    var body: some View {
        AIPlatformSettings(
            title: "在工作台显示 Navi", displayDetail: preferences.conversationDisplayDetail(for: .navi),
            isDisplayed: Binding(get: { preferences.naviComposerEnabled }, set: onChange),
            connection: check.summary(for: availability),
            resultIdentifier: check.hasResult ? "nexus-navi-connection-result" : nil
        ) {
            Button("检查连接") {
                Task { await checkConnection() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(check == .checking)
        } options: {
            if availability == .authorizationRequired {
                SettingsListGroup(title: "应用权限") {
                    SettingsControlRow(
                        symbol: "hand.raised", title: "辅助功能",
                        detail: "允许 Nexus 访问 Navi 聊天窗口", active: false
                    ) {
                        Button("打开应用权限", action: openPermissions)
                    }
                }
            }
        }
        .task(id: preferences.naviComposerEnabled) {
            refreshAvailability()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAvailability()
        }
    }

    private func refreshAvailability() {
        let shouldCheck = NexusEdition.current.allowsAutomaticDiscovery(isEnabled: preferences.naviComposerEnabled)
        let current: NaviDesktopAvailability = shouldCheck ? NaviDesktopBridge.availability() : .unchecked
        if current != availability {
            availability = current
            check = .unchecked
        }
    }

    private func checkConnection() async {
        guard check != .checking else { return }
        availability = NaviDesktopBridge.availability()
        guard availability == .ready else {
            check = .failed(availability.message ?? "请检查本机 Navi。")
            return
        }
        check = .checking
        do {
            try await NaviDesktopBridge().checkConnection()
            if check == .checking { check = .connected }
        } catch {
            if check == .checking { check = .failed(error.localizedDescription) }
        }
    }
}
