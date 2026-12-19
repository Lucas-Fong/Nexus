import Combine
import Foundation
import NotchUsageCore

@MainActor
final class DSHChatModel: ObservableObject {
    let conversation = ChatModelDispatchModel()
    @Published private(set) var configuration = DSHConfigurationStore.load(fallback: DSHConfiguration(apiKeyFile: ""))
    @Published private(set) var resolvedExecutable: String?
    @Published private(set) var connectionState: WorkspaceStatus = .unconfigured
    @Published private(set) var connectionCheck: DSHConnectionCheck = .unchecked
    var connectionDetail: String { connectionCheck.summary.detail }
    @Published private(set) var replyStatus: String?
    @Published private(set) var isTesting = false
    @Published private(set) var sessionID: String?
    @Published private(set) var isOpeningDesktop = false
    @Published private(set) var desktopHandoffStatus: String?

    private let runner = DSHTaskRunner()
    private let connectionRunner = DSHTaskRunner()
    private let desktopDispatcher = DSHDesktopTaskDispatcher(automation: DSHDesktopAccessibilityBridge())
    private var submittedAttachments: [URL] = []
    private var incomingSessionID: String?
    private var replyDeadline: Task<Void, Never>?
    private var connectionDeadline: Task<Void, Never>?
    private var testDirectory: URL?

    init() {
        if NexusEdition.current == .local { prepareForUse() }
    }

    func prepareForUse() {
        guard !isTesting, resolvedExecutable == nil else { return }
        updateExecutableAvailability()
    }

    func save(_ newConfiguration: DSHConfiguration) {
        if newConfiguration != configuration {
            reset()
            finishConnectionTest()
            configuration = newConfiguration
            DSHConfigurationStore.save(newConfiguration)
        }
        updateExecutableAvailability()
    }

    private func updateExecutableAvailability() {
        resolvedExecutable = configuration.resolvedExecutable
        let available = resolvedExecutable != nil
        conversation.modelName = available ? "DSH" : nil
        connectionState = available && NexusEdition.current == .local ? .ready : .unconfigured
        connectionCheck = available ? .available : .missingCLI
    }

    func send(_ prompt: String, attachments: [URL]) -> Bool {
        guard !conversation.isSending, !isOpeningDesktop, conversation.modelName != nil else { return false }
        let turn = ChatModelTurn(prompt: prompt, attachmentNames: attachments.map(\.lastPathComponent))
        let task: String
        do {
            task = try DSHChatAttachments.task(prompt: prompt, files: attachments)
        } catch {
            conversation.errorMessage = error.localizedDescription
            return false
        }
        do {
            try runner.run(
                task: task, configuration: configuration, permissionMode: .readOnly,
                sessionID: sessionID, useHarnessCredentials: configuration.apiKeyFile.isEmpty
            ) {
                [weak self] event in
                MainActor.assumeIsolated { self?.receive(event, turnID: turn.id) }
            }
        } catch {
            conversation.errorMessage = DSHErrorPresentation.message(for: error.localizedDescription)
            return false
        }

        if let previous = conversation.turns.last, !previous.completed, previous.prompt == prompt {
            conversation.turns.removeLast()
        }
        conversation.turns.append(turn)
        submittedAttachments = attachments
        conversation.errorMessage = nil
        desktopHandoffStatus = nil
        conversation.isSending = true
        incomingSessionID = nil
        replyStatus = "正在连接 DSH…"
        replyDeadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(180))
            guard !Task.isCancelled, let self else { return }
            stop()
            conversation.errorMessage = "等待 DSH 回复超时"
        }
        return true
    }

    func retry() -> Bool {
        guard let turn = conversation.turns.last, !turn.completed else { return false }
        let attachments = submittedAttachments
        guard send(turn.prompt, attachments: attachments) else { return false }
        if conversation.draft == turn.prompt && conversation.attachmentDraft.files == attachments {
            conversation.draft = ""
            conversation.attachmentDraft.clear()
        }
        return true
    }

    private func receive(_ event: DSHEvent, turnID: UUID) {
        guard conversation.isSending, let index = conversation.turns.indices.last,
              conversation.turns[index].id == turnID else { return }
        switch event {
        case let .session(id):
            if !id.isEmpty { incomingSessionID = id }
        case let .status(phase):
            if phase == "step_start" { replyStatus = "DSH 正在处理…" }
        case let .text(delta):
            conversation.turns[index].reply += delta
            replyStatus = "DSH 正在回复…"
        case let .tool(name):
            replyStatus = "DSH 正在使用 \(name)…"
        case let .final(text, ok, error):
            if !text.isEmpty { conversation.turns[index].reply = text }
            conversation.turns[index].completed = ok
            if ok {
                sessionID = incomingSessionID ?? sessionID
                if NexusEdition.current == .beta, !isTesting,
                   !conversation.turns[index].reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    connectionState = .ready
                    connectionCheck = .connected
                }
            } else {
                conversation.errorMessage = DSHErrorPresentation.message(for: error)
                if conversation.draft.isEmpty && conversation.attachmentDraft.files.isEmpty {
                    conversation.draft = conversation.turns[index].prompt
                    conversation.attachmentDraft.restore(submittedAttachments)
                }
            }
            finishReply()
            replyStatus = nil
        case .diagnostic:
            break
        }
    }

    func stop() {
        guard conversation.isSending else { return }
        runner.cancel()
        finishReply()
        replyStatus = "已停止回复"
    }

    private func finishReply() {
        replyDeadline?.cancel()
        replyDeadline = nil
        incomingSessionID = nil
        conversation.isSending = false
    }

    func reset() {
        stop()
        sessionID = nil
        submittedAttachments = []
        conversation.turns = []
        desktopHandoffStatus = nil
        conversation.errorMessage = nil
        replyStatus = nil
    }

    func continueInDesktop() async -> Bool {
        guard let sessionID, !conversation.isSending, !isOpeningDesktop else { return false }
        isOpeningDesktop = true
        desktopHandoffStatus = "正在 DSH 中打开当前会话…"
        defer { isOpeningDesktop = false }

        switch await desktopDispatcher.openExistingSession(sessionID) {
        case .opened:
            desktopHandoffStatus = "已在 DSH 中打开当前会话"
            return true
        case .invalidSession:
            desktopHandoffStatus = "这条 DSH 对话还没有可打开的会话"
        case .accessibilityPermissionRequired:
            desktopHandoffStatus = "请允许 Nexus 使用辅助功能，再次点击即可继续"
            DSHDesktopAccessibilityBridge.requestAccessibilityPermission()
        case .desktopUnavailable:
            desktopHandoffStatus = "无法打开 DeepSeek Harness 桌面端"
        case .searchUnavailable:
            desktopHandoffStatus = "DSH 未能定位当前会话，请回到 DSH 工作区后重试"
        case .refreshDeferred:
            desktopHandoffStatus = "DSH 会话列表需要刷新。请处理 DSH 中的任务或草稿后重试"
        case .sessionNotFound:
            desktopHandoffStatus = "DSH 未找到这条会话"
        }
        return false
    }

    func testConnection() {
        guard !isTesting else { return }
        updateExecutableAvailability()
        guard resolvedExecutable != nil else { return }
        isTesting = true
        connectionState = .busy
        connectionCheck = .checking
        var testConfiguration = configuration

        do {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("Nexus-DSH-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            testDirectory = directory
            testConfiguration.workingDirectory = directory.path

            try connectionRunner.run(
                task: "仅回复 DSH_OK。这是连接测试，请勿使用工具。",
                configuration: testConfiguration, permissionMode: .readOnly,
                cancelOnToolCall: true, useHarnessCredentials: testConfiguration.apiKeyFile.isEmpty
            ) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if case let .final(text, ok, error) = event {
                        let replied = ok && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        self.connectionState = replied ? .ready : .error
                        self.connectionCheck = replied ? .connected : .failed(DSHErrorPresentation.message(for: error))
                        self.finishConnectionTest()
                    }
                }
            }
            connectionDeadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(45))
                guard !Task.isCancelled, let self else { return }
                connectionState = .error
                connectionCheck = .failed("等待 DSH 回复超时")
                finishConnectionTest()
            }
        } catch {
            connectionState = .error
            connectionCheck = .failed(DSHErrorPresentation.message(for: error.localizedDescription))
            finishConnectionTest()
        }
    }

    func finishConnectionTest() {
        connectionRunner.cancel()
        connectionDeadline?.cancel()
        connectionDeadline = nil
        if let directory = testDirectory { try? FileManager.default.removeItem(at: directory) }
        testDirectory = nil
        isTesting = false
    }
}
