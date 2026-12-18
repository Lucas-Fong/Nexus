import Darwin
import Foundation

public enum UsageClientError: Error, Equatable, Sendable {
    case cliNotFound
    case processFailed
    case timedOut
    case invalidResponse
}

public struct CodexUsageClient: CodexUsageFetching, Sendable {
    private let executablePath: String?
    private let timeout: TimeInterval
    private let processEnvironment: [String: String]

    public init(
        executablePath: String? = nil,
        timeout: TimeInterval = 8,
        processEnvironment: [String: String]? = nil
    ) {
        self.executablePath = executablePath
        self.timeout = timeout
        self.processEnvironment = processEnvironment ?? LocalCLIEnvironment.resolved()
    }

    public func fetch(now: Date) async throws -> UsageSnapshot {
        guard let executablePath = executablePath ?? CodexExecutableLocator.locate() else {
            throw UsageClientError.cliNotFound
        }
        return try await Task.detached(priority: .utility) {
            try LocalJSONRPCConnection.withCodex(
                executablePath: executablePath, environment: processEnvironment, timeout: timeout
            ) { connection in
                let response = try connection.request(id: 2, method: "account/rateLimits/read")
                do {
                    return try UsagePayloadDecoder.decode(response, now: now)
                } catch {
                    throw UsageClientError.invalidResponse
                }
            }
        }.value
    }
}

struct LocalJSONRPCConnection {
    private let input: FileHandle
    private let reader: JSONRPCLineReader
    private let deadline: DispatchTime
    private let usesJSONRPCVersion: Bool

    static func withCodex<Result>(
        executablePath: String,
        environment: [String: String],
        timeout: TimeInterval,
        perform: (Self) throws -> Result
    ) throws -> Result {
        try withProcess(executablePath: executablePath, arguments: ["app-server", "--stdio"],
                        environment: environment, timeout: timeout) { connection in
            let response = try connection.request(id: 1, method: "initialize", params: [
                "clientInfo": [
                    "name": "CodexNotch",
                    "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
                ]
            ])
            try JSONRPCResponseValidator.validateSuccess(response)
            return try perform(connection)
        }
    }

    static func withProcess<Result>(
        executablePath: String,
        arguments: [String],
        directory: URL? = nil,
        environment: [String: String],
        timeout: TimeInterval,
        usesJSONRPCVersion: Bool = false,
        perform: (Self) throws -> Result
    ) throws -> Result {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw UsageClientError.processFailed
        }

        let reader = JSONRPCLineReader(fileHandle: output.fileHandleForReading)
        defer {
            reader.stop()
            input.fileHandleForWriting.closeFile()
            terminateAndWait(for: process)
            output.fileHandleForReading.closeFile()
        }

        return try perform(Self(
            input: input.fileHandleForWriting,
            reader: reader,
            deadline: .now() + .milliseconds(Int(timeout * 1_000)),
            usesJSONRPCVersion: usesJSONRPCVersion
        ))
    }

    func request(id: Int, method: String, params: [String: Any]? = nil) throws -> Data {
        var request: [String: Any] = ["id": id, "method": method]
        if usesJSONRPCVersion { request["jsonrpc"] = "2.0" }
        if let params {
            request["params"] = params
        }
        try write(request)
        return try reader.response(withID: id, deadline: deadline)
    }

    func notifyInitialized() throws {
        try write(["method": "initialized", "params": [:]])
    }

    private func write(_ object: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: object)
        data.append(0x0A)
        try input.write(contentsOf: data)
    }

    private static func terminateAndWait(for process: Process) {
        guard process.isRunning else { return }

        process.terminate()
        wait(for: process, until: Date().addingTimeInterval(0.25))

        if process.isRunning {
            _ = Darwin.kill(process.processIdentifier, SIGKILL)
            wait(for: process, until: Date().addingTimeInterval(0.25))
        }
    }

    private static func wait(for process: Process, until deadline: Date) {
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
    }
}

private final class JSONRPCLineReader: @unchecked Sendable {
    private let fileHandle: FileHandle
    private let lock = NSLock()
    private let updateSignal = DispatchSemaphore(value: 0)
    private var buffer = Data()
    private var isClosed = false

    init(fileHandle: FileHandle) {
        self.fileHandle = fileHandle
        fileHandle.readabilityHandler = { [weak self] handle in
            self?.append(handle.availableData)
        }
    }

    func stop() {
        fileHandle.readabilityHandler = nil
    }

    func response(withID expectedID: Int, deadline: DispatchTime) throws -> Data {
        while true {
            lock.lock()
            let response = nextResponse(withID: expectedID)
            let closed = isClosed
            lock.unlock()

            if let response {
                return response
            }
            if closed {
                throw UsageClientError.processFailed
            }
            if updateSignal.wait(timeout: deadline) == .timedOut {
                throw UsageClientError.timedOut
            }
        }
    }

    private func append(_ data: Data) {
        lock.lock()
        if data.isEmpty {
            isClosed = true
        } else {
            buffer.append(data)
        }
        lock.unlock()
        updateSignal.signal()
    }

    private func nextResponse(withID expectedID: Int) -> Data? {
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.prefix(upTo: newline)
            buffer.removeSubrange(...newline)
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  object["method"] == nil,
                  let identifier = object["id"] as? NSNumber,
                  identifier.intValue == expectedID else {
                continue
            }
            return Data(line)
        }
        return nil
    }
}
