import Combine
import Foundation
import NotchUsageCore

@MainActor
final class DSHChatModel: ObservableObject {
    let conversation = ChatModelDispatchModel()
    @Published private(set) var configuration = DSHConfigurationStore.load(fallback: DSHConfiguration(apiKeyFile: ""))
    @Published private(set) var connectionState: WorkspaceStatus = .unconfigured
    @Published private(set) var connectionDetail = "尚未测试 DSH 对话"
    @Published private(set) var replyStatus: String?
    @Published private(set) var isTesting = false

    private let runner = DSHTaskRunner()
    private let connectionRunner = DSHTaskRunner()
    private var sessionID: String?
    private var incomingSessionID: String?
    private var replyDeadline: Task<Void, Never>?
    private var connectionDeadline: Task<Void, Never>?
    private var testDirectory: URL?

    init() {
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
        let available = configuration.resolvedExecutable != nil
        conversation.modelName = available ? "DSH" : nil
        connectionState = .unconfigured
        connectionDetail = available ? "已找到 DSH CLI，尚未测试模型回复" : "尚未找到可执行的 DSH CLI"
    }

    func send(_ prompt: String) -> Bool {
        guard !conversation.isSending, conversation.modelName != nil else { return false }
        let turn = ChatModelTurn(prompt: prompt)
        do {
            try runner.run(
                task: prompt, configuration: configuration, permissionMode: .readOnly,
                sessionID: sessionID, useHarnessCredentials: configuration.apiKeyFile.isEmpty
            ) {
                [weak self] event in
                MainActor.assumeIsolated { self?.receive(event, turnID: turn.id) }
            }
        } catch {
            connectionState = .error
            connectionDetail = DSHErrorPresentation.message(for: error.localizedDescription)
            conversation.errorMessage = connectionDetail
            return false
        }

        if let previous = conversation.turns.last, !previous.completed, previous.prompt == prompt {
            conversation.turns.removeLast()
        }
        conversation.turns.append(turn)
        conversation.errorMessage = nil
        conversation.isSending = true
        incomingSessionID = nil
        replyStatus = "正在连接 DSH…"
        replyDeadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(180))
            guard !Task.isCancelled, let self else { return }
            stop()
            replyStatus = "等待 DSH 回复超时"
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
                connectionState = .ready
                connectionDetail = "DSH 已返回回复"
            } else {
                connectionState = .error
                connectionDetail = DSHErrorPresentation.message(for: error)
                conversation.errorMessage = connectionDetail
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
        conversation.turns = []
        conversation.errorMessage = nil
        replyStatus = nil
    }

    func testConnection() {
        guard !isTesting, configuration.resolvedExecutable != nil else { return }
        isTesting = true
        connectionState = .busy
        connectionDetail = "正在等待 DSH 回复…"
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
                        self.connectionDetail = replied ? "连接成功，已收到 DSH 模型回复" : DSHErrorPresentation.message(for: error)
                        self.finishConnectionTest()
                    }
                }
            }
            connectionDeadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(45))
                guard !Task.isCancelled, let self else { return }
                connectionState = .error
                connectionDetail = "等待 DSH 回复超时"
                finishConnectionTest()
            }
        } catch {
            connectionState = .error
            connectionDetail = DSHErrorPresentation.message(for: error.localizedDescription)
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
