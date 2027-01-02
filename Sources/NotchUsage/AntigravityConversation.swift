import AppKit
import SwiftUI
import NotchUsageCore

@MainActor
final class AntigravityConversation: ObservableObject {
    private struct Review {
        let prompt: String
        let sessionID: String?
    }

    let model = ChatModelDispatchModel()
    @Published private(set) var connection: AntigravityConnection = .unchecked
    @Published private(set) var isWorking = false
    @Published private(set) var sessionID: String?
    @Published private var review: Review?
    @Published private var desktopMatch: AntigravityChatAnchor?
    @Published private var lastCLIDiagnostic: String?
    private lazy var runner = AntigravityCLIRunner()
    private let desktop = AntigravityDesktopBridge()
    private var isContinuingExistingSession = false
    private var previousIDs: Set<String> = []
    private var control: AntigravityCLIControl?
    private var lastCheckedVersion: String?

    var canSend: Bool { !isWorking && review == nil }
    var canCreateConversation: Bool { canSend }
    var canSelectExistingSession: Bool { canSend && model.turns.isEmpty }
    var canRefreshReply: Bool { !isWorking && (review?.sessionID ?? sessionID) != nil }
    var canContinueInDesktop: Bool { !isWorking && review == nil && desktopMatch != nil }
    var needsReview: Bool { review != nil }
    var reviewSessionID: String? { review?.sessionID }
    var canMarkUndelivered: Bool { model.turns.last?.reply.isEmpty == true }
    var canCopyCLIDiagnostic: Bool { !isWorking && lastCLIDiagnostic != nil }
    var notice: String? {
        if let status = model.errorMessage ?? model.activityMessage { return status }
        if review != nil { return "请先核对 Antigravity 原会话，再从更多操作确认结果。" }
        if isContinuingExistingSession && model.turns.isEmpty { return "下一条消息将续接所选 Antigravity 会话。" }
        return nil
    }

    init() { model.modelName = "Antigravity" }

    func checkConnection() {
        guard !isWorking else { return }
        connection = .checking
        perform {
            do {
                let version = try await self.runner.check()
                self.lastCheckedVersion = version
                self.connection = .available(version)
            } catch {
                self.lastCheckedVersion = nil
                self.connection = .unavailable(error.localizedDescription)
            }
        }
    }

    func send(_ prompt: String) -> Bool {
        guard canSend else { return false }
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            model.errorMessage = AntigravityCLIError.invalidDirectory.localizedDescription
            return false
        }
        let directory = NexusEdition.current.dataDirectory(in: support)
            .appendingPathComponent("Antigravity", isDirectory: true)
        let originalID = sessionID
        let control = AntigravityCLIControl()
        self.control = control
        desktopMatch = nil
        lastCLIDiagnostic = nil
        model.turns.append(.init(prompt: prompt))
        let index = model.turns.count - 1
        model.isSending = true
        model.activityMessage = "正在启动 agy…"
        perform {
            defer { self.control = nil }
            var started = false
            var observedID: String?
            var outcome: AntigravityCLIOutcome = .unconfirmed
            var failure: Error?
            do {
                for try await event in self.runner.chat(prompt: prompt, directory: directory, sessionID: originalID,
                                                        previousIDs: self.previousIDs, control: control) {
                    switch event {
                    case .started:
                        started = true
                        if self.connection != .connected { self.connection = .available(self.lastCheckedVersion) }
                        if !self.model.isStopping { self.model.activityMessage = "正在等待 Antigravity 回复…" }
                    case let .update(id, reply):
                        if !started, self.connection != .connected {
                            self.connection = .available(self.lastCheckedVersion)
                        }
                        started = true
                        observedID = id
                        self.previousIDs.insert(id)
                        self.model.turns[index].reply = reply
                        if !reply.isEmpty && !self.model.isStopping {
                            self.model.activityMessage = "Antigravity 正在回复…"
                        }
                    case let .finished(result, diagnostic):
                        outcome = result
                        self.lastCLIDiagnostic = diagnostic
                    case let .failedOutput(diagnostic):
                        self.lastCLIDiagnostic = diagnostic
                    }
                }
            } catch {
                failure = error
            }

            if outcome == .completed, let observedID {
                self.sessionID = observedID
                self.model.turns[index].completed = true
                self.connection = .connected
                return
            }

            if !started {
                self.model.turns.remove(at: index)
                if self.model.draft.isEmpty { self.model.draft = prompt }
                if let failure {
                    self.connection = .unavailable(failure.localizedDescription)
                    self.model.errorMessage = failure.localizedDescription
                } else {
                    self.model.errorMessage = "已在发送前取消。"
                }
                return
            }

            if outcome == .sourceStopped, let observedID, !self.model.turns[index].reply.isEmpty {
                self.sessionID = observedID
                self.model.errorMessage = "Antigravity 已确认停止。"
                return
            }

            self.review = Review(prompt: prompt, sessionID: observedID ?? originalID)
            if self.model.draft.isEmpty { self.model.draft = prompt }
            let detail: String
            switch outcome {
            case .sourceStopped: detail = "Antigravity 已确认停止，本条消息仍待核对。"
            case .locallyStopped: detail = "本机 agy 已退出，源端是否停止仍待核对。"
            case .completed, .unconfirmed: detail = failure?.localizedDescription ?? "agy 未确认本轮回复完成。"
            }
            self.model.errorMessage = detail + " 请核对原会话后再继续。"
            if self.connection != .connected { self.connection = .available(self.lastCheckedVersion) }
        }
        return true
    }

    func stop() {
        guard let control, !model.isStopping else { return }
        model.isStopping = true
        model.activityMessage = "正在停止本机 agy…"
        control.stop()
    }

    func newConversation() {
        guard canCreateConversation else { return }
        sessionID = nil
        isContinuingExistingSession = false
        desktopMatch = nil
        lastCLIDiagnostic = nil
        model.turns = []
        model.errorMessage = nil
    }

    @discardableResult
    func selectExistingSession(_ input: String) -> Bool {
        guard canSelectExistingSession, let id = AntigravityCLIStream.pastedSessionIdentifier(input) else {
            return false
        }
        sessionID = id
        isContinuingExistingSession = true
        previousIDs.insert(id)
        desktopMatch = nil
        lastCLIDiagnostic = nil
        model.errorMessage = nil
        return true
    }

    func refreshReply() {
        guard canRefreshReply, let id = review?.sessionID ?? sessionID else { return }
        let expected = anchor(for: id)
        desktopMatch = nil
        perform {
            // agy --conversation resumes the session. It cannot be used as a read-only refresh.
            let fallback = "未能从桌面端核对同一会话。可通过更多操作复制原 agy 会话命令。"
            guard let snapshot = try? await self.desktop.snapshot(for: id) else {
                self.model.errorMessage = fallback
                return
            }
            if let review = self.review {
                // Pre-existing turns may already contain the same prompt.
                guard !self.isContinuingExistingSession else {
                    self.model.errorMessage = "请在原会话核对这次发送，再从更多操作确认结果。"
                    return
                }
                let before = AntigravityChatAnchor(sessionID: id, prompts: self.model.turns.dropLast().map(\.prompt))
                switch before.preparing(review.prompt).delivery(in: snapshot) {
                case .confirmed:
                    if !snapshot.isGenerating { self.confirmDelivery(received: true, sessionID: id) }
                case .pending:
                    self.model.errorMessage = "原会话暂未显示该消息。请核对后从更多操作确认。"
                    return
                case .conflict:
                    self.model.errorMessage = fallback
                    return
                }
            } else if !expected.matches(snapshot, allowingEarlierTurns: self.isContinuingExistingSession) {
                self.model.errorMessage = fallback
                return
            }
            if let index = self.model.turns.indices.last, let reply = snapshot.turns.last?.reply,
               !reply.isEmpty, !self.model.turns[index].completed {
                let previous = self.model.turns[index].reply
                if !previous.hasPrefix(reply) { self.model.turns[index].reply = reply }
                self.model.turns[index].completed = !snapshot.isGenerating
            }
            if self.review == nil, !snapshot.isGenerating { self.desktopMatch = snapshot.anchor }
            if snapshot.isGenerating { self.model.errorMessage = "Antigravity 仍在生成，可稍后再刷新。" }
        }
    }

    func continueInDesktop(onOpened: @escaping () -> Void) {
        guard canContinueInDesktop, let desktopMatch else { return }
        perform {
            do {
                try await self.desktop.open(desktopMatch)
                onOpened()
            } catch {
                self.desktopMatch = nil
                self.model.errorMessage = "未能定位 Antigravity 桌面端的同一会话。"
            }
        }
    }

    func copyResumeCommand() {
        guard canCopyResumeCommand, let id = review?.sessionID ?? sessionID,
              AntigravityCLIStream.sessionIdentifier(id) == id else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("agy --conversation " + id, forType: .string)
    }

    var canCopyResumeCommand: Bool { !isWorking && (review?.sessionID ?? sessionID) != nil }

    func copyCLIDiagnostic() {
        guard canCopyCLIDiagnostic, let lastCLIDiagnostic else { return }
        let version = lastCheckedVersion.map { "上次检测到的 agy 版本 \($0)\n" } ?? ""
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(version + lastCLIDiagnostic, forType: .string)
    }

    func confirmDelivery(received: Bool) {
        guard !isWorking, received || canMarkUndelivered, let id = review?.sessionID else { return }
        confirmDelivery(received: received, sessionID: id)
    }

    func acknowledgeUnknownSession() {
        guard !isWorking, let review, review.sessionID == nil else { return }
        model.turns.removeLast()
        self.review = nil
        model.errorMessage = "本轮已结束。下一条消息将开启新会话。"
    }

    private func confirmDelivery(received: Bool, sessionID: String) {
        guard let review else { return }
        if received {
            self.sessionID = sessionID
            if model.draft == review.prompt { model.draft = "" }
        } else {
            model.turns.removeLast()
        }
        self.review = nil
        model.errorMessage = nil
    }

    private func anchor(for id: String) -> AntigravityChatAnchor {
        AntigravityChatAnchor(sessionID: id, prompts: model.turns.map(\.prompt))
    }

    private func perform(_ operation: @escaping @MainActor () async -> Void) {
        isWorking = true
        model.errorMessage = nil
        Task {
            defer {
                isWorking = false
                model.isSending = false
                model.isStopping = false
                model.activityMessage = nil
            }
            await operation()
        }
    }
}

struct AntigravitySettingsView: View {
    @ObservedObject var conversation: AntigravityConversation
    @State private var existingSessionID = ""
    let preferences: PopupWorkspacePreferences
    let onChange: (Bool) -> Void

    var body: some View {
        AIPlatformSettings(
            title: "在工作台显示 Antigravity",
            displayDetail: preferences.conversationDisplayDetail(for: .antigravity),
            isDisplayed: Binding(get: { preferences.antigravityComposerEnabled }, set: onChange),
            connection: conversation.connection.summary
        ) {
            Button("检查连接", action: conversation.checkConnection)
                .buttonStyle(.borderedProminent)
                .disabled(conversation.isWorking)
        } options: {
            SettingsListGroup(title: "续聊已有会话") {
                VStack(alignment: .leading, spacing: 8) {
                    if let sessionID = conversation.sessionID {
                        Text("当前会话 ID \(sessionID)")
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                    if conversation.canSelectExistingSession {
                        HStack {
                            TextField("Antigravity 会话 ID", text: $existingSessionID)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(selectExistingSession)
                            Button("选定会话", action: selectExistingSession)
                                .disabled(AntigravityCLIStream.pastedSessionIdentifier(existingSessionID) == nil)
                        }
                        Text("选定后，工作台的下一条消息会续接该会话。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else if !conversation.isWorking {
                        Text("切换会话前，请先处理待核对消息，再在工作台新建对话。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }
    }

    private func selectExistingSession() {
        if conversation.selectExistingSession(existingSessionID) { existingSessionID = "" }
    }
}
