import Darwin
import Foundation

package final class AntigravityCLIControl: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    package init() {}
    package func stop() { lock.withLock { stopped = true } }
    var isStopped: Bool { lock.withLock { stopped } }
}

package struct AntigravityCLIRunner: Sendable {
    package enum Event: Sendable {
        case started
        case update(sessionID: String, reply: String)
        case finished(AntigravityCLIOutcome, diagnostic: String?, issue: AntigravityCLIIncompleteReply?)
        case failedOutput(diagnostic: String)
    }

    private let environment: [String: String]

    package init(environment: [String: String] = LocalCLIEnvironment.resolved()) {
        self.environment = environment
    }

    package static func executable(in environment: [String: String], isExecutable: (String) -> Bool) -> String? {
        let candidates = (environment["PATH"] ?? "").split(separator: ":")
            .filter { $0.hasPrefix("/") }.map { "\($0)/agy" }
        let override = [environment["AGY_BIN"]].compactMap { $0 }.filter { $0.hasPrefix("/") }
        return (override + candidates).first(where: isExecutable)
    }

    package static func arguments(prompt: String, sessionID: String?) -> [String] {
        var flags = ["--mode", "plan", "--disable-slash-commands", "--output-format", "stream-json"]
        if let sessionID { flags += ["--conversation", sessionID] }
        // Protect a prompt beginning with an option from being interpreted as a CLI flag.
        return flags + ["--print", prompt.hasPrefix("-") ? "\n" + prompt : prompt]
    }

    package func check() async throws -> String? {
        try await Task.detached(priority: .utility) {
            let path = try resolveExecutable()
            let help = try readProbe(path, flag: "--help")
            guard help.contains("--print"), help.contains("--output-format"), help.contains("stream-json"),
                  help.contains("--conversation"), help.contains("--mode"), help.contains("--disable-slash-commands")
            else { throw AntigravityCLIError.incompatibleCLI }
            let version = (try? readProbe(path, flag: "--version")) ?? ""
            return Self.version(in: version) ?? Self.version(in: help)
        }.value
    }

    package func chat(prompt: String, directory: URL, sessionID: String?, previousIDs: Set<String>,
                      control: AntigravityCLIControl) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(2)) { stream in
            stream.onTermination = { termination in
                if case .cancelled = termination { control.stop() }
            }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try runChat(prompt: prompt, directory: directory, sessionID: sessionID,
                                previousIDs: previousIDs, control: control, stream: stream)
                    stream.finish()
                } catch {
                    stream.finish(throwing: error)
                }
            }
        }
    }

    private func runChat(prompt: String, directory: URL, sessionID: String?, previousIDs: Set<String>,
                         control: AntigravityCLIControl,
                         stream: AsyncThrowingStream<Event, Error>.Continuation) throws {
        guard !control.isStopped else {
            stream.yield(.finished(.locallyStopped, diagnostic: nil, issue: nil))
            return
        }
        let path = try resolveExecutable()
        if let sessionID, AntigravityCLIStream.sessionIdentifier(sessionID) != sessionID {
            throw AntigravityCLIError.sessionMismatch
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            throw AntigravityCLIError.invalidDirectory
        }

        var output = AntigravityCLIStream(expectedID: sessionID, previousIDs: previousIDs)
        func publish(_ id: String, _ reply: String) {
            stream.yield(.update(sessionID: id, reply: reply))
        }

        var exitStatus: Int32?
        var started = false
        var standardError = Data()
        do {
            let exit = try run(path, arguments: Self.arguments(prompt: prompt, sessionID: sessionID),
                               directory: directory, control: control, timeout: 180, onStarted: {
                started = true
                stream.yield(.started)
            }, onExit: { exitStatus = $0 }, consumeStderr: { chunk in
                // Only the error category leaves this method.
                standardError.append(contentsOf: chunk.prefix(16_384 - standardError.count))
            }) { chunk in
                try output.receive(chunk, onUpdate: publish)
                return output.hasTerminalEvent
            }
            try output.finishOutput(requestedStop: exit.requestedStop, onUpdate: publish)
            let outcome = output.outcome(exitStatus: exit.status, requestedStop: exit.requestedStop)
            let issue = outcome == .unconfirmed
                ? output.incompleteReply(exitStatus: exit.status, standardError: standardError) : nil
            let diagnostic = started
                ? output.diagnostic(exitStatus: exit.status, requestedStop: exit.requestedStop, issue: issue) : nil
            stream.yield(.finished(outcome, diagnostic: diagnostic, issue: issue))
        } catch {
            if started {
                let diagnostic = output.diagnostic(exitStatus: exitStatus, requestedStop: control.isStopped)
                if control.isStopped, error as? AntigravityCLIError == .invalidOutput {
                    stream.yield(.finished(.locallyStopped, diagnostic: diagnostic, issue: nil))
                    return
                }
                stream.yield(.failedOutput(diagnostic: diagnostic))
            }
            throw error
        }
    }

    private func resolveExecutable() throws -> String {
        guard let path = Self.executable(in: environment, isExecutable: {
            FileManager.default.isExecutableFile(atPath: $0)
        }) else { throw AntigravityCLIError.missingCLI }
        return path
    }

    private func readProbe(_ path: String, flag: String) throws -> String {
        var result = Data()
        let exit = try run(path, arguments: [flag], readStderr: true,
                           control: AntigravityCLIControl(), timeout: 4) { chunk in
            result.append(chunk)
            guard result.count <= 100_000 else { throw AntigravityCLIError.invalidOutput }
            return false
        }
        // Some CLIs print usage to stderr and return a nonzero code for --help.
        guard exit.status == 0 || flag == "--help" else { throw AntigravityCLIError.incompatibleCLI }
        return String(decoding: result, as: UTF8.self)
    }

    private static func version(in output: String) -> String? {
        let text = output.replacingOccurrences(of: #"\u001B\[[0-9;]*m"#, with: "", options: .regularExpression)
        for line in text.split(whereSeparator: \.isNewline) {
            let value = line.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: #"(?i)\A(?:antigravity cli|agy version|agy)\s+v?"#,
                                      with: "", options: .regularExpression)
            if value.range(of: #"\A\d{1,5}\.\d{1,5}\.\d{1,5}\z"#, options: .regularExpression) != nil {
                return value
            }
        }
        return nil
    }

    private func run(_ path: String, arguments: [String], directory: URL? = nil, readStderr: Bool = false,
                     control: AntigravityCLIControl, timeout: TimeInterval, onStarted: () -> Void = {},
                     onExit: (Int32) -> Void = { _ in },
                     consumeStderr: ((Data) -> Void)? = nil,
                     consume: (Data) throws -> Bool) throws -> (status: Int32?, requestedStop: Bool) {
        guard !control.isStopped else { return (nil, true) }
        let process = Process()
        let pipe = Pipe()
        let errorPipe = !readStderr && consumeStderr != nil ? Pipe() : nil
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        if readStderr { process.standardError = pipe }
        else if let errorPipe { process.standardError = errorPipe }
        else { process.standardError = FileHandle.nullDevice }
        do {
            try process.run()
        } catch {
            throw AntigravityCLIError.launchFailed
        }
        onStarted()

        let handle = pipe.fileHandleForReading
        let errorHandle = errorPipe?.fileHandleForReading
        defer {
            if process.isRunning {
                _ = Darwin.kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            onExit(Self.exitStatus(of: process))
            try? handle.close()
            try? errorHandle?.close()
        }
        var descriptors = [
            pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN | POLLHUP), revents: 0),
            pollfd(fd: errorHandle?.fileDescriptor ?? -1, events: Int16(POLLIN | POLLHUP), revents: 0)
        ]
        var lastActivity = ProcessInfo.processInfo.systemUptime
        let deadline = lastActivity + timeout
        var finishing = false
        var interruptAt: TimeInterval?
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            if control.isStopped, interruptAt == nil, process.isRunning {
                process.interrupt()
                interruptAt = now
            }
            if let interruptAt, now - interruptAt >= 1, process.isRunning {
                _ = Darwin.kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            if interruptAt == nil, (now >= deadline || (finishing && now - lastActivity >= 3)) {
                throw AntigravityCLIError.timedOut
            }
            if descriptors.allSatisfy({ $0.fd == -1 }) {
                if !process.isRunning { break }
                Thread.sleep(forTimeInterval: 0.02)
                continue
            }
            let ready = descriptors.withUnsafeMutableBufferPointer {
                Darwin.poll($0.baseAddress, nfds_t($0.count), 100)
            }
            if ready < 0 {
                if errno == EINTR { continue }
                throw AntigravityCLIError.invalidOutput
            }
            if ready == 0 {
                if !process.isRunning { break }
                continue
            }
            if descriptors.contains(where: { $0.revents & Int16(POLLERR | POLLNVAL) != 0 }) {
                throw AntigravityCLIError.invalidOutput
            }
            if descriptors[1].revents != 0, let errorHandle {
                let chunk = errorHandle.availableData
                if chunk.isEmpty {
                    descriptors[1].fd = -1
                } else {
                    consumeStderr?(chunk)
                }
            }
            if descriptors[0].revents != 0 {
                let chunk = handle.availableData
                if chunk.isEmpty {
                    descriptors[0].fd = -1
                } else {
                    lastActivity = now
                    finishing = try consume(chunk)
                }
            }
        }
        process.waitUntilExit()
        return (Self.exitStatus(of: process), control.isStopped)
    }

    private static func exitStatus(of process: Process) -> Int32 {
        process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
    }
}
