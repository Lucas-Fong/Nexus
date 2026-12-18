import Foundation

public enum CodexTaskDispatchError: Error, Equatable, Sendable {
    case emptyPrompt, invalidDirectory, cliNotFound, launchFailed, rejected, connectionLost
    case unreadableAttachment(String)
}

public struct CodexTaskReceipt: Sendable {
    public let threadID: String
}

public enum CodexTaskEvent: Sendable {
    case completed, failed, interrupted, needsAttention, connectionLost
}

public enum CodexChatEvent: Sendable {
    case accepted(threadID: String)
    case delta(String)
    case working(Bool)
    case needsAttention
}

public enum CodexChatError: Error, Equatable {
    case failed, interrupted, timedOut
}

public enum CodexTaskExecutableLocator {
    public static func preferredPath(environment: [String: String], desktopPath: String,
                                     fallbackPath: String?, isExecutable: (String) -> Bool) -> String? {
        let override = environment["CODEX_BIN"].flatMap { $0.isEmpty ? nil : $0 }
        return ([override, desktopPath, fallbackPath].compactMap { $0 }).first(where: isExecutable)
    }

    public static func locate() -> String? {
        preferredPath(
            environment: ProcessInfo.processInfo.environment,
            desktopPath: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            fallbackPath: CodexExecutableLocator.locate(),
            isExecutable: FileManager.default.isExecutableFile(atPath:)
        )
    }
}

public struct CodexTaskDispatcher: Sendable {
    private let executablePath: String?
    private let environment: [String: String]

    public init(executablePath: String? = nil, environment: [String: String]? = nil) {
        self.executablePath = executablePath
        self.environment = environment ?? LocalCLIEnvironment.resolved()
    }

    public func send(
        prompt: String,
        workingDirectory: URL,
        model: String? = nil,
        onEvent: @escaping @Sendable (CodexTaskEvent) -> Void = { _ in }
    ) async throws -> CodexTaskReceipt {
        try await send(prompt: prompt, workingDirectory: workingDirectory, threadID: nil, model: model,
                       control: nil, onChatEvent: { _ in }, onEvent: onEvent)
    }

    public func chat(prompt: String, attachments: [URL] = [], workingDirectory: URL, threadID: String?, model: String? = nil,
                     control: CodexChatControl = CodexChatControl()) -> AsyncThrowingStream<CodexChatEvent, Error> {
        AsyncThrowingStream { stream in
            Task {
                do {
                    _ = try await send(prompt: prompt, attachments: attachments, workingDirectory: workingDirectory,
                                       threadID: threadID, model: model,
                                       control: control, onChatEvent: { stream.yield($0) }) { event in
                        switch event {
                        case .completed: stream.finish()
                        case .failed: stream.finish(throwing: CodexChatError.failed)
                        case .interrupted: stream.finish(throwing: CodexChatError.interrupted)
                        case .connectionLost:
                            if let error = control.shutdownError { stream.finish(throwing: error) }
                            else { stream.finish(throwing: CodexTaskDispatchError.connectionLost) }
                        case .needsAttention: stream.yield(.needsAttention)
                        }
                    }
                } catch {
                    stream.finish(throwing: control.shutdownError ?? error)
                }
            }
        }
    }

    private func send(
        prompt: String,
        attachments: [URL] = [],
        workingDirectory: URL,
        threadID: String?,
        model: String?,
        control: CodexChatControl?,
        onChatEvent: @escaping @Sendable (CodexChatEvent) -> Void,
        onEvent: @escaping @Sendable (CodexTaskEvent) -> Void
    ) async throws -> CodexTaskReceipt {
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { throw CodexTaskDispatchError.emptyPrompt }
        var isDirectory: ObjCBool = false
        guard workingDirectory.isFileURL,
              FileManager.default.fileExists(atPath: workingDirectory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { throw CodexTaskDispatchError.invalidDirectory }
        let turnInput = try CodexChatAttachments.turnInput(prompt: prompt, attachments: attachments)
        guard let executablePath = executablePath ?? CodexTaskExecutableLocator.locate() else {
            throw CodexTaskDispatchError.cliNotFound
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                Self.run(executablePath: executablePath, environment: environment, turnInput: turnInput,
                         directory: workingDirectory, resumeThreadID: threadID, model: model, continuation: continuation, control: control,
                         onChatEvent: onChatEvent, onEvent: onEvent)
            }
        }
    }

    private static func run(executablePath: String, environment: [String: String], turnInput: [[String: String]],
                            directory: URL, resumeThreadID: String?, model: String?, continuation: CheckedContinuation<CodexTaskReceipt, Error>,
                            control: CodexChatControl?,
                            onChatEvent: @escaping @Sendable (CodexChatEvent) -> Void,
                            onEvent: @escaping @Sendable (CodexTaskEvent) -> Void) {
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["app-server", "--stdio"]
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            continuation.resume(throwing: CodexTaskDispatchError.launchFailed)
            return
        }
        let startTimer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        startTimer.schedule(deadline: .now() + 120)
        startTimer.setEventHandler {
            if process.isRunning { process.terminate() }
        }
        startTimer.resume()
        let writeLock = NSLock()
        @Sendable func write(_ object: [String: Any]) throws {
            try writeLock.withLock {
                var bytes = try JSONSerialization.data(withJSONObject: object)
                bytes.append(10)
                try input.fileHandleForWriting.write(contentsOf: bytes)
            }
        }

        let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        watchdog.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250))
        watchdog.setEventHandler {
            guard let control, process.isRunning else { return }
            switch control.poll() {
            case .none: break
            case .interrupt(let threadID, let turnID):
                try? write(["id": 4, "method": "turn/interrupt", "params": ["threadId": threadID, "turnId": turnID]])
            case .terminate: process.terminate()
            }
        }
        watchdog.resume()
        defer {
            watchdog.cancel()
            startTimer.cancel()
            writeLock.withLock { try? input.fileHandleForWriting.close() }
            try? output.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        var accepted = false
        var threadID: String?
        var turnID: String?
        var streamedItems: Set<String> = []
        var activeTools: Set<String> = []
        var buffer = Data()
        var finished = false
        do {
            try write(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "CodexNotch", "version": "1.0"]]])
            while !finished {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer.prefix(upTo: end))
                    buffer.removeSubrange(...end)
                    guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                    if let id = (object["id"] as? NSNumber)?.intValue, object["method"] == nil {
                        if id == 4 { continue }
                        if object["error"] != nil { throw CodexTaskDispatchError.rejected }
                        let result = object["result"] as? [String: Any] ?? [:]
                        if id == 1 {
                            try write(["method": "initialized", "params": [:]])
                            var params = ["cwd": directory.path]
                            if let resumeThreadID { params["threadId"] = resumeThreadID }
                            if let model { params["model"] = model }
                            try write(["id": 2, "method": resumeThreadID == nil ? "thread/start" : "thread/resume", "params": params])
                        } else if id == 2 {
                            guard let thread = result["thread"] as? [String: Any], let id = thread["id"] as? String, !id.isEmpty else { throw CodexTaskDispatchError.rejected }
                            threadID = id
                            try write(["id": 3, "method": "turn/start", "params": ["threadId": id, "input": turnInput]])
                        } else if id == 3 {
                            guard let threadID else { throw CodexTaskDispatchError.rejected }
                            turnID = (result["turn"] as? [String: Any])?["id"] as? String
                            accepted = true
                            control?.accepted(threadID: threadID, turnID: turnID)
                            onChatEvent(.accepted(threadID: threadID))
                            startTimer.cancel()
                            continuation.resume(returning: CodexTaskReceipt(threadID: threadID))
                        }
                    } else if let method = object["method"] as? String {
                        if let id = object["id"] {
                            // A desktop app-server instance cannot answer this client's requests.
                            // Do not leave an approval or question waiting invisibly.
                            onEvent(.needsAttention)
                            try write(["id": id, "error": ["code": -32601, "message": "Open this conversation in Codex to continue."]])
                        } else if let params = object["params"] as? [String: Any] {
                            if let eventThread = params["threadId"] as? String, eventThread != threadID { continue }
                            if let eventTurn = params["turnId"] as? String, let turnID, eventTurn != turnID { continue }
                            if method.hasPrefix("item/") { control?.markActivity() }
                            if let item = params["item"] as? [String: Any], let itemID = item["id"] as? String,
                               let type = item["type"] as? String,
                               ["commandExecution", "fileChange", "mcpToolCall", "dynamicToolCall", "collabAgentToolCall", "webSearch"].contains(type) {
                                let wasWorking = !activeTools.isEmpty
                                if method == "item/started" { activeTools.insert(itemID) }
                                if method == "item/completed" { activeTools.remove(itemID) }
                                if wasWorking != !activeTools.isEmpty { onChatEvent(.working(!activeTools.isEmpty)) }
                            }
                            if method == "item/agentMessage/delta", let delta = params["delta"] as? String {
                                if let itemID = params["itemId"] as? String { streamedItems.insert(itemID) }
                                onChatEvent(.delta(delta))
                                continue
                            }
                            if method == "item/completed", let item = params["item"] as? [String: Any],
                               item["type"] as? String == "agentMessage", let itemID = item["id"] as? String,
                               !streamedItems.contains(itemID), let text = item["text"] as? String {
                                onChatEvent(.delta(text))
                                continue
                            }
                            guard method == "turn/completed" else { continue }
                            let turn = params["turn"] as? [String: Any]
                            if let eventTurn = turn?["id"] as? String, let turnID, eventTurn != turnID { continue }
                            switch turn?["status"] as? String {
                            case "completed": onEvent(.completed)
                            case "failed": onEvent(.failed)
                            default: onEvent(.interrupted)
                            }
                            finished = true
                            break
                        }
                    }
                }
            }
            if finished && !accepted {
                continuation.resume(throwing: CodexTaskDispatchError.connectionLost)
            } else if !finished {
                if accepted { onEvent(.connectionLost) }
                else { continuation.resume(throwing: CodexTaskDispatchError.connectionLost) }
            }
        } catch {
            if accepted { onEvent(.connectionLost) }
            else { continuation.resume(throwing: error) }
        }
    }
}
