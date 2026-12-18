import Darwin
import Foundation

public enum WorkBuddyChatEvent: Equatable, Sendable {
    case delta(String)
    case completed(String)
}

public enum WorkBuddyChatError: LocalizedError, Sendable {
    case missingCLI, launchFailed, loginRequired, failed, timedOut, stopped

    public var errorDescription: String? {
        switch self {
        case .missingCLI: "未找到 CodeBuddy CLI"
        case .launchFailed: "无法启动 CodeBuddy CLI"
        case .loginRequired: "请先在 CodeBuddy CLI 中登录"
        case .failed: "CodeBuddy 回复中断，可以重试"
        case .timedOut: "CodeBuddy 长时间无响应，可以重试"
        case .stopped: "已停止本轮"
        }
    }
}

public final class WorkBuddyChatControl: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    public init() {}

    public func stop() {
        lock.withLock { stopped = true }
    }

    fileprivate var isStopped: Bool {
        lock.withLock { stopped }
    }
}

public struct WorkBuddyChatRunner: Sendable {
    static let restrictedArguments = [
        "--tools", "", "--setting-sources", "", "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#
    ]

    private let executablePath: String?
    private let environment: [String: String]

    public init(executablePath: String? = nil, environment: [String: String]? = nil) {
        self.executablePath = executablePath
        var environment = environment ?? LocalCLIEnvironment.resolved()
        environment["DISABLE_AUTOUPDATER"] = "1"
        self.environment = environment
    }

    public func chat(
        prompt: String, directory: URL, sessionID: UUID, resuming: Bool,
        model: String? = nil, control: WorkBuddyChatControl
    ) -> AsyncThrowingStream<WorkBuddyChatEvent, Error> {
        AsyncThrowingStream { stream in
            stream.onTermination = { _ in control.stop() }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try run(prompt: prompt, directory: directory, sessionID: sessionID, resuming: resuming,
                            model: model, control: control, stream: stream)
                    stream.finish()
                } catch {
                    stream.finish(throwing: error)
                }
            }
        }
    }

    private func run(
        prompt: String, directory: URL, sessionID: UUID, resuming: Bool, model: String?, control: WorkBuddyChatControl,
        stream: AsyncThrowingStream<WorkBuddyChatEvent, Error>.Continuation
    ) throws {
        guard let executablePath = executablePath ?? WorkBuddyExecutableLocator.locate() else {
            throw WorkBuddyChatError.missingCLI
        }
        guard !control.isStopped else { throw WorkBuddyChatError.stopped }
        let process = Process()
        let output = Pipe()
        let identifier = sessionID.uuidString.lowercased()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.currentDirectoryURL = directory
        process.environment = environment
        var arguments = [
            resuming ? "--resume" : "--session-id", identifier,
            "--print", "--output-format", "stream-json", "--include-partial-messages", "--verbose"
        ] + Self.restrictedArguments
        if let model { arguments += ["--model", model] }
        process.arguments = arguments + ["--", prompt]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw WorkBuddyChatError.launchFailed
        }

        let handle = output.fileHandleForReading
        defer {
            Self.stopAndReap(process)
            try? handle.close()
        }

        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN | POLLHUP), revents: 0)
        var buffer = Data()
        var lastActivity = ProcessInfo.processInfo.systemUptime
        var completedReply: String?
        while true {
            if control.isStopped { throw WorkBuddyChatError.stopped }
            let idle = ProcessInfo.processInfo.systemUptime - lastActivity
            if idle > (completedReply == nil ? 180 : 3) { throw WorkBuddyChatError.timedOut }
            let ready = Darwin.poll(&descriptor, 1, 100)
            if ready < 0 {
                if errno == EINTR { continue }
                throw WorkBuddyChatError.failed
            }
            guard ready > 0 else { continue }
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            lastActivity = ProcessInfo.processInfo.systemUptime
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 10) {
                let bytes = buffer.prefix(upTo: newline)
                buffer.removeSubrange(...newline)
                guard let message = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any] else {
                    continue
                }
                switch message["type"] as? String {
                case "stream_event":
                    if let event = message["event"] as? [String: Any],
                       event["type"] as? String == "content_block_delta",
                       let delta = event["delta"] as? [String: Any],
                       delta["type"] as? String == "text_delta", let text = delta["text"] as? String {
                        stream.yield(.delta(text))
                    }
                case "result":
                    let reply = message["result"] as? String ?? ""
                    if message["is_error"] as? Bool == true {
                        let diagnostic = reply + " " + (message["errors"] as? [String] ?? []).joined(separator: " ")
                        let loginRequired = diagnostic.range(
                            of: #"(?i)login|log in|authenticat|登录"#, options: .regularExpression
                        ) != nil
                        throw loginRequired ? WorkBuddyChatError.loginRequired : WorkBuddyChatError.failed
                    }
                    guard message["session_id"] as? String == identifier else { throw WorkBuddyChatError.failed }
                    completedReply = reply
                default:
                    continue
                }
            }
        }
        guard let completedReply, !control.isStopped else {
            throw control.isStopped ? WorkBuddyChatError.stopped : WorkBuddyChatError.failed
        }
        stream.yield(.completed(completedReply))
    }

    private static func stopAndReap(_ process: Process) {
        let cleanupDeadline = ProcessInfo.processInfo.systemUptime + 0.25
        while process.isRunning && ProcessInfo.processInfo.systemUptime < cleanupDeadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if process.isRunning {
            process.interrupt()
            let deadline = ProcessInfo.processInfo.systemUptime + 0.5
            while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        if process.isRunning { _ = Darwin.kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
    }
}
