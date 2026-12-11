import Foundation

public enum DSHEvent: Equatable, Sendable {
    case session(id: String)
    case status(phase: String)
    case text(String)
    case tool(String)
    case final(text: String, ok: Bool, error: String?)
    case diagnostic(String)
}

public enum DSHRunnerError: Error, LocalizedError, Equatable {
    case emptyTask
    case executableNotFound
    case apiKeyUnavailable
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyTask:
            "请输入要发送给 DSH 的任务"
        case .executableNotFound:
            "找不到 dsh 可执行文件，请在 DSH 设置中指定路径"
        case .apiKeyUnavailable:
            DSHConfigurationError.apiKeyUnavailable.errorDescription
        case let .launchFailed(message):
            "启动 DSH 失败：\(message)"
        }
    }
}

public enum DSHStreamParser {
    public static func parse(line: String) -> DSHEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return .diagnostic(trimmed)
        }

        switch object["type"] as? String {
        case "session":
            return .session(id: object["sessionId"] as? String ?? "")
        case "status":
            return .status(phase: firstString(in: object, keys: ["phase", "status"]) ?? "")
        case "text":
            return firstString(in: object, keys: ["text", "delta", "content"]).map(DSHEvent.text)
        case "tool_call", "tool":
            return .tool(firstString(in: object, keys: ["name", "tool", "toolName"]) ?? "tool")
        case "error":
            return .final(text: "", ok: false, error: firstString(in: object, keys: ["message", "error"]) ?? "未知错误")
        case "final":
            let text = object["text"] as? String ?? ""
            let reason = object["reason"] as? [String: Any]
            let kind = reason?["kind"] as? String
            let nestedError = reason?["error"] as? [String: Any]
            return .final(text: text, ok: kind == "completed", error: nestedError?["message"] as? String)
        default:
            return nil
        }
    }

    private static func firstString(in object: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = object[key] as? String, !value.isEmpty {
                return value
            }
        }
        return nil
    }
}

/// 启动一个独立的本机 DSH 会话，并把 NDJSON 事件送回主队列。
public final class DSHTaskRunner: @unchecked Sendable {
    public typealias EventHandler = @Sendable (DSHEvent) -> Void

    private final class Run: @unchecked Sendable {
        let process: Process
        let output: Pipe
        let eventHandler: EventHandler
        let cancelOnToolCall: Bool
        let credentialsPatch: URL?
        var lineBuffer = Data()
        var terminalEvent: DSHEvent?
        var didTerminate = false
        var didReachEOF = false
        var didDrainOutput = false
        var didFinish = false

        init(
            process: Process, output: Pipe, cancelOnToolCall: Bool,
            credentialsPatch: URL?, eventHandler: @escaping EventHandler
        ) {
            self.process = process
            self.output = output
            self.cancelOnToolCall = cancelOnToolCall
            self.credentialsPatch = credentialsPatch
            self.eventHandler = eventHandler
        }
    }

    private let lock = NSLock()
    private var currentRun: Run?

    public init() {}

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return currentRun?.process.isRunning ?? false
    }

    public func run(
        task: String,
        configuration: DSHConfiguration,
        permissionMode: DSHPermissionMode? = nil,
        cancelOnToolCall: Bool = false,
        sessionID: String? = nil,
        useHarnessCredentials: Bool = false,
        onEvent: @escaping EventHandler
    ) throws {
        let task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty else { throw DSHRunnerError.emptyTask }
        guard let executable = configuration.resolvedExecutable else { throw DSHRunnerError.executableNotFound }
        guard useHarnessCredentials || configuration.hasAPIKey() else { throw DSHRunnerError.apiKeyUnavailable }
        cancel()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        let credentialsPatch: URL?
        do {
            credentialsPatch = useHarnessCredentials ? try Self.makeCredentialsPatch() : nil
        } catch {
            throw DSHRunnerError.launchFailed(error.localizedDescription)
        }
        process.arguments = configuration.arguments(
            task: task, permissionMode: permissionMode, sessionID: sessionID, profilePatch: credentialsPatch
        )
        process.currentDirectoryURL = URL(fileURLWithPath: configuration.resolvedWorkingDirectory)
        process.environment = configuration.environment()

        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let run = Run(
            process: process,
            output: output,
            cancelOnToolCall: cancelOnToolCall,
            credentialsPatch: credentialsPatch,
            eventHandler: onEvent
        )
        lock.lock()
        currentRun = run
        lock.unlock()

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                self?.outputDidReachEOF(for: run)
                return
            }
            self?.consume(data, for: run)
        }
        process.terminationHandler = { [weak self] process in
            self?.processDidTerminate(run, status: process.terminationStatus)
        }

        do {
            try process.run()
            lock.lock()
            let isCurrentRun = currentRun === run
            lock.unlock()
            if !isCurrentRun, process.isRunning { process.terminate() }
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            Self.removeCredentialsPatch(credentialsPatch)
            lock.lock()
            if currentRun === run { currentRun = nil }
            lock.unlock()
            throw DSHRunnerError.launchFailed(error.localizedDescription)
        }
    }

    public func cancel() {
        lock.lock()
        let run = currentRun
        currentRun = nil
        lock.unlock()
        run?.output.fileHandleForReading.readabilityHandler = nil
        run?.process.terminationHandler = nil
        if run?.process.isRunning == true { run?.process.terminate() }
        Self.removeCredentialsPatch(run?.credentialsPatch)
    }

    private static func makeCredentialsPatch() throws -> URL {
        // Headless disables the Harness credential service by default. Enable it
        // for just this process, leaving the user's profile and credentials intact.
        let patch = FileManager.default.temporaryDirectory
            .appendingPathComponent("Nexus-DSH-Credentials-\(UUID().uuidString).yml")
        try "- id: credentials\n  disabled: false\n".write(to: patch, atomically: true, encoding: .utf8)
        return patch
    }

    private static func removeCredentialsPatch(_ patch: URL?) {
        if let patch { try? FileManager.default.removeItem(at: patch) }
    }

    private func consume(_ data: Data, for run: Run) {
        lock.lock()
        guard currentRun === run, !run.didReachEOF else {
            lock.unlock()
            return
        }
        run.lineBuffer.append(data)
        var lines: [Data] = []
        while let newline = run.lineBuffer.firstIndex(of: 0x0A) {
            lines.append(Data(run.lineBuffer[..<newline]))
            run.lineBuffer.removeSubrange(run.lineBuffer.startIndex...newline)
        }
        lock.unlock()

        lines.forEach { parseAndHandle($0, for: run) }
    }

    private func outputDidReachEOF(for run: Run) {
        lock.lock()
        guard currentRun === run, !run.didReachEOF else {
            lock.unlock()
            return
        }
        run.didReachEOF = true
        let remainder = run.lineBuffer
        run.lineBuffer.removeAll(keepingCapacity: false)
        lock.unlock()
        if !remainder.isEmpty { parseAndHandle(remainder, for: run) }

        lock.lock()
        guard currentRun === run else {
            lock.unlock()
            return
        }
        run.didDrainOutput = true
        let terminationStatus = run.didTerminate ? run.process.terminationStatus : nil
        lock.unlock()
        if let terminationStatus { finishIfNeeded(run, status: terminationStatus) }
    }

    private func processDidTerminate(_ run: Run, status: Int32) {
        run.process.terminationHandler = nil
        lock.lock()
        guard currentRun === run else {
            lock.unlock()
            return
        }
        run.didTerminate = true
        let outputWasDrained = run.didDrainOutput
        lock.unlock()
        if outputWasDrained { finishIfNeeded(run, status: status) }
    }

    private func parseAndHandle(_ data: Data, for run: Run) {
        let line = String(decoding: data, as: UTF8.self)
        guard let event = DSHStreamParser.parse(line: line) else { return }

        if case .final = event {
            lock.lock()
            guard currentRun === run else {
                lock.unlock()
                return
            }
            run.terminalEvent = event
            lock.unlock()
            return
        }

        if case .tool = event, run.cancelOnToolCall, run.process.isRunning {
            // Stop at the first tool event before dispatching it to AppMain's main-actor callback.
            run.process.terminate()
        }
        dispatch(event, for: run)
    }

    private func finishIfNeeded(_ run: Run, status: Int32) {
        lock.lock()
        guard currentRun === run, run.didTerminate, run.didDrainOutput, !run.didFinish else {
            lock.unlock()
            return
        }
        run.didFinish = true
        let event = run.terminalEvent ?? .final(
            text: "",
            ok: false,
            error: status == 0 ? "DSH 未返回任务终态" : "DSH 退出码 \(status)"
        )
        lock.unlock()

        // Deliver completion after process shutdown so a resumed turn sees the
        // persisted session and cannot terminate the preceding turn on launch.
        Self.removeCredentialsPatch(run.credentialsPatch)
        dispatch(event, for: run)
    }

    private func dispatch(_ event: DSHEvent, for run: Run) {
        DispatchQueue.main.async {
            self.lock.lock()
            let isCurrentRun = self.currentRun === run
            self.lock.unlock()
            guard isCurrentRun else { return }
            run.eventHandler(event)
        }
    }
}
