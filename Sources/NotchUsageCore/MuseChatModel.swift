import Foundation
import Combine

@MainActor
package final class MuseChatModel: ObservableObject {
    private enum Activity: Equatable {
        case waitingForEcho, waitingForReply, replying, noReply

        var title: String {
            switch self {
            case .waitingForEcho: "等待主聊天回显…"
            case .waitingForReply: "等待 Muse 回复…"
            case .replying: "Muse 正在回复…"
            case .noReply: "暂未收到 Muse 回复"
            }
        }
    }

    package enum State: Equatable {
        case disconnected, opening, connected, reconnecting, waitingToRetry, authorizationRequired, unavailable

        package var title: String {
            switch self {
            case .disconnected: "CLI 未连接"
            case .opening: "正在连接主聊天…"
            case .connected: "主聊天已连接"
            case .reconnecting: "CLI 正在重连…"
            case .waitingToRetry: "等待自动重连…"
            case .authorizationRequired: "CLI 尚未授权"
            case .unavailable: "Muse 连接失败"
            }
        }
    }

    @Published package private(set) var state: State = .disconnected
    @Published package private(set) var version: String?
    @Published package private(set) var issue: String?
    @Published private var activity: Activity?
    @Published private var unconfirmedMessages: [String] = []
    @Published package private(set) var sending = false
    @Published package private(set) var transcript = MuseCLITranscript()
    @Published package var draft = ""

    private enum ConnectionAttempt {
        case startup, manual, automatic(Int), delayed(Int)

        var label: String {
            switch self {
            case .startup: "首次自动连接"
            case .manual: "手动连接"
            case let .automatic(number): "自动重连第 \(number) 次"
            case let .delayed(number): "延时自动重连第 \(number) 次"
            }
        }
    }

    private let connectionLog: MuseConnectionLog?
    private let clock = ContinuousClock()
    private var outageStartedAt: ContinuousClock.Instant?
    private var currentAttempt: ConnectionAttempt = .startup
    private var bridgeReady = false
    private let makeProcess: @MainActor () throws -> any MuseCLIConnection
    private let requestTimeout: Duration
    private let reconnectGrace: Duration
    private let retryDelay: Duration
    private let backgroundRetryDelays: [Duration]
    private var process: (any MuseCLIConnection)?
    private var attemptedConnection = false
    private var deadline: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var recoveryRetriesRemaining = 0
    private var backgroundRetryCount = 0
    private var didOpenMainChat = false
    private var outstanding: (id: Int, text: String)?
    private var nextID = 2

    package convenience init() {
        self.init(makeProcess: {
            guard let python = MuseCLIProcess.locatePython() else { throw ConnectionError.missingCLI }
            return try MuseCLIProcess(python: python)
        }, connectionLogURL: MuseConnectionLog.defaultURL)
    }

    package init(
        makeProcess: @escaping @MainActor () throws -> any MuseCLIConnection,
        requestTimeout: Duration = .seconds(35),
        reconnectGrace: Duration = .seconds(15),
        retryDelay: Duration = .seconds(3),
        connectionLogURL: URL? = nil,
        backgroundRetryDelays: [Duration] = [.seconds(60), .seconds(120), .seconds(300)]
    ) {
        connectionLog = connectionLogURL.map(MuseConnectionLog.init(url:))
        self.makeProcess = makeProcess
        self.requestTimeout = requestTimeout
        self.reconnectGrace = reconnectGrace
        self.retryDelay = retryDelay
        self.backgroundRetryDelays = backgroundRetryDelays
    }

    private enum ConnectionError: Error { case missingCLI }

    package var canSend: Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return state == .connected && !sending && !text.isEmpty && text.utf8.count <= 16_000
    }

    package var canConnect: Bool {
        state == .disconnected || state == .authorizationRequired || state == .unavailable || state == .waitingToRetry
    }

    package var unsentMessage: String? { unconfirmedMessages.first }
    package var connectionLogURL: URL? { connectionLog?.url }

    package var status: String {
        if let issue { return issue }
        guard state == .connected else { return state.title }
        if sending { return "正在提交…" }
        if unsentMessage != nil { return "发送结果未确认，请先核对主聊天。" }
        return activity?.title ?? state.title
    }

    package var isResponding: Bool {
        state == .connected && (sending || (activity != nil && activity != .noReply))
    }

    package var hasReplyIssue: Bool {
        state == .connected && !isResponding && (unsentMessage != nil || activity == .noReply)
    }

    package func connectOnFirstUse() {
        guard !attemptedConnection, state == .disconnected else { return }
        connect(using: .startup)
    }

    package func connect() {
        connect(using: .manual)
    }

    private func connect(using attempt: ConnectionAttempt) {
        guard process == nil, canConnect else { return }
        cancelRecoveryTask()
        recoveryRetriesRemaining = 0
        attemptedConnection = true
        issue = nil
        state = .opening
        startProcess(for: attempt)
    }

    private func startProcess(for attempt: ConnectionAttempt) {
        bridgeReady = false
        currentAttempt = attempt
        connectionLog?.record("开始\(attempt.label)")
        do {
            let process = try makeProcess()
            self.process = process
            armDeadline()
            Task { [weak self] in
                for await record in process.records {
                    guard let self, self.process === process else { return }
                    receive(record, from: process)
                }
                self?.processExited(process)
            }
        } catch ConnectionError.missingCLI {
            connectionFailed("找不到 muse-cli。", diagnostic: .init(.missingCLI, at: .launch))
        } catch {
            connectionFailed("无法启动 Muse CLI。", diagnostic: .init(.launch, at: .launch))
        }
    }

    package func disconnect() {
        disconnect(reason: "手动断开")
    }

    package func shutdown() {
        disconnect(reason: "Nexus 退出")
    }

    private func disconnect(reason: String) {
        if state != .disconnected { connectionLog?.record(reason) }
        outageStartedAt = nil
        backgroundRetryCount = 0
        attemptedConnection = true
        issue = nil
        stopProcess(nextState: .disconnected)
    }

    package func send() {
        guard canSend, let process else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = nextID
        nextID += 1
        do {
            try process.write(.init(id: id, action: .send(text)))
            draft = ""
            outstanding = (id, text)
            sending = true
            issue = nil
            armDeadline()
        } catch {
            connectionFailed("CLI 已断开，草稿已保留。", diagnostic: .init(.pipe, at: .send))
        }
    }

    package func recoverUnconfirmedMessage() {
        guard draft.isEmpty, !unconfirmedMessages.isEmpty else { return }
        draft = unconfirmedMessages.removeFirst()
    }

    private func receive(_ record: MuseCLIRecord, from process: any MuseCLIConnection) {
        if record.id == 1 {
            finishOpening(record)
        } else if let id = record.id, id == outstanding?.id {
            finishSending(record)
        } else if let event = record.event, let data = record.data {
            switch event {
            case "ready":
                guard data.demo == false, let version = data.version else {
                    connectionFailed("Muse CLI 握手失败。", diagnostic: .init(.response, at: .launch))
                    return
                }
                self.version = version
                bridgeReady = true
                do { try process.write(.init(id: 1, action: .openMainChat)) }
                catch {
                    connectionFailed("无法打开 Muse 主聊天。", diagnostic: .init(.pipe, at: .openChat))
                }
            case "connection":
                switch data.state {
                case "auth_needed":
                    handleAuthorizationStatus(data.connectionDiagnostic(at: didOpenMainChat ? .gateway : .openChat))
                case "offline" where state == .connected:
                    noteFailure(data.connectionDiagnostic(at: .gateway))
                    connectionLog?.record("等待 Muse CLI 自行恢复")
                    activity = nil
                    state = .reconnecting
                    scheduleRecovery(after: reconnectGrace) { $0.restartBridgeForRecovery() }
                case "online" where state == .reconnecting && didOpenMainChat:
                    cancelRecoveryTask()
                    markConnected(via: "Muse CLI 自行重连")
                default:
                    break
                }
            case "message", "draft":
                if data.isMainChat, didOpenMainChat, let message = data.message {
                    transcript.merge([message])
                    if message.role == .assistant && !message.text.isEmpty {
                        activity = message.isFinal ? nil : .replying
                    }
                }
            case "thinking" where data.isMainChat:
                activity = .waitingForReply
            case "idle" where data.isMainChat:
                activity = data.replied == true ? nil : .noReply
            default:
                break
            }
        }
    }

    private func finishOpening(_ record: MuseCLIRecord) {
        deadline?.cancel()
        if let error = record.error, error.kind == "auth" {
            handleAuthorizationStatus(error.diagnostic(at: .openChat))
        } else if record.result?.chat?.isMainChat == true {
            var history = state == .reconnecting ? transcript : MuseCLITranscript()
            history.merge(record.result?.messages ?? [])
            transcript = history
            didOpenMainChat = true
            recoveryRetriesRemaining = 0
            markConnected(via: currentAttempt.label)
        } else {
            let diagnostic = record.error?.diagnostic(at: .openChat) ?? .init(.response, at: .openChat)
            connectionFailed("无法打开 Muse 主聊天。", diagnostic: diagnostic)
        }
    }

    private func finishSending(_ record: MuseCLIRecord) {
        deadline?.cancel()
        if record.result?.sent == true {
            outstanding = nil
            sending = false
            activity = .waitingForEcho
        } else {
            preserveUnconfirmed()
            if let error = record.error {
                let diagnostic = error.diagnostic(at: .send)
                if error.kind == "auth" {
                    handleAuthorizationStatus(diagnostic)
                } else {
                    connectionLog?.record("提交结果未确认 · \(diagnostic.description)")
                }
            }
        }
    }

    private var requestStage: MuseConnectionIssue.Stage {
        if outstanding != nil { return .send }
        return bridgeReady ? .openChat : .launch
    }

    private func handleAuthorizationStatus(_ diagnostic: MuseConnectionIssue) {
        if diagnostic.kind == .authorization {
            noteFailure(diagnostic)
            stopProcess(nextState: .authorizationRequired)
        } else {
            connectionFailed("Muse 会话服务暂不可用。", diagnostic: diagnostic)
        }
    }

    private func noteFailure(_ diagnostic: MuseConnectionIssue) {
        if outageStartedAt == nil { outageStartedAt = clock.now }
        let event = state == .connected ? "连接中断" : "连接异常"
        connectionLog?.record("\(event) · \(diagnostic.description)")
    }

    private func markConnected(via method: String) {
        if let outageStartedAt {
            let seconds = outageStartedAt.duration(to: clock.now).components.seconds
            connectionLog?.record("主聊天已连接 · \(method)已恢复 · 中断约 \(seconds) 秒")
        } else {
            connectionLog?.record("主聊天已连接 · \(method)")
        }
        outageStartedAt = nil
        backgroundRetryCount = 0
        state = .connected
    }

    private func preserveUnconfirmed() {
        guard let outstanding else { return }
        unconfirmedMessages.append(outstanding.text)
        self.outstanding = nil
        sending = false
    }

    private func armDeadline() {
        deadline?.cancel()
        deadline = Task { [weak self] in
            guard let timeout = self?.requestTimeout else { return }
            do { try await Task.sleep(for: timeout) } catch { return }
            guard let self, !Task.isCancelled else { return }
            connectionFailed("CLI 等待超时，可重新连接。", diagnostic: .init(.timeout, at: requestStage))
        }
    }

    private func processExited(_ process: any MuseCLIConnection) {
        guard self.process === process else { return }
        let stage: MuseConnectionIssue.Stage = didOpenMainChat && outstanding == nil ? .gateway : requestStage
        connectionFailed("Muse CLI 已退出，可重新连接。", diagnostic: .init(.processExit, at: stage))
    }

    private func restartBridgeForRecovery() {
        stopProcess(nextState: .reconnecting)
        recoveryRetriesRemaining = 1
        startProcess(for: .automatic(1))
    }

    private func connectionFailed(_ message: String, diagnostic: MuseConnectionIssue) {
        noteFailure(diagnostic)
        if didOpenMainChat {
            restartBridgeForRecovery()
            return
        }
        if state == .reconnecting, recoveryRetriesRemaining > 0 {
            recoveryRetriesRemaining -= 1
            stopProcess(nextState: .reconnecting)
            scheduleRecovery(after: retryDelay) { $0.startProcess(for: .automatic(2)) }
            return
        }
        if diagnostic.isRetryable, !backgroundRetryDelays.isEmpty {
            waitForBackgroundRetry(after: diagnostic)
        } else {
            if state == .reconnecting { connectionLog?.record("自动重连已结束 · 等待手动重试") }
            issue = state == .reconnecting ? "Muse 自动重连失败。\(message)" : message
            stopProcess(nextState: .unavailable)
        }
    }

    private func waitForBackgroundRetry(after diagnostic: MuseConnectionIssue) {
        let index = min(backgroundRetryCount, backgroundRetryDelays.count - 1)
        let delay = backgroundRetryDelays[index]
        let seconds = delay.components.seconds
        issue = "\(diagnostic.description)。约 \(seconds) 秒后自动重连。"
        connectionLog?.record("等待延时自动重连 · \(seconds) 秒后尝试")
        stopProcess(nextState: .waitingToRetry)
        scheduleRecovery(after: delay) { model in
            model.backgroundRetryCount += 1
            model.issue = nil
            model.state = .reconnecting
            model.startProcess(for: .delayed(model.backgroundRetryCount))
        }
    }

    private func scheduleRecovery(after delay: Duration, action: @escaping @MainActor (MuseChatModel) -> Void) {
        cancelRecoveryTask()
        recoveryTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            recoveryTask = nil
            action(self)
        }
    }

    private func cancelRecoveryTask() {
        recoveryTask?.cancel()
        recoveryTask = nil
    }

    private func stopProcess(nextState: State) {
        cancelRecoveryTask()
        deadline?.cancel()
        deadline = nil
        preserveUnconfirmed()
        process?.stop()
        process = nil
        activity = nil
        didOpenMainChat = false
        state = nextState
    }
}
