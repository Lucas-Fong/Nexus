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
        self.executablePath = executablePath ?? CodexExecutableLocator.locate()
        self.timeout = timeout
        self.processEnvironment = processEnvironment ?? LocalCLIEnvironment.resolved()
    }

    public func fetch(now: Date) async throws -> UsageSnapshot {
        guard let executablePath else { throw UsageClientError.cliNotFound }
        return try await Task.detached(priority: .utility) {
            try Self.fetchSynchronously(
                executablePath: executablePath,
                timeout: timeout,
                now: now,
                processEnvironment: processEnvironment
            )
        }.value
    }

    private static func fetchSynchronously(
        executablePath: String,
        timeout: TimeInterval,
        now: Date,
        processEnvironment: [String: String]
    ) throws -> UsageSnapshot {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["app-server", "--stdio"]
        process.environment = processEnvironment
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

        let deadline = DispatchTime.now() + .milliseconds(Int(timeout * 1_000))
        try write(request(id: 1, method: "initialize", params: [
            "clientInfo": [
                "name": "CodexNotch",
                "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            ]
        ]), to: input.fileHandleForWriting)
        let initializationResponse = try reader.response(withID: 1, deadline: deadline)
        try JSONRPCResponseValidator.validateSuccess(initializationResponse)

        try write(request(id: 2, method: "account/rateLimits/read", params: nil), to: input.fileHandleForWriting)
        let response = try reader.response(withID: 2, deadline: deadline)

        do {
            return try UsagePayloadDecoder.decode(response, now: now)
        } catch {
            throw UsageClientError.invalidResponse
        }
    }

    private static func request(id: Int, method: String, params: Any?) -> [String: Any] {
        var request: [String: Any] = ["id": id, "method": method]
        if let params {
            request["params"] = params
        }
        return request
    }

    private static func write(_ object: [String: Any], to handle: FileHandle) throws {
        var data = try JSONSerialization.data(withJSONObject: object)
        data.append(0x0A)
        try handle.write(contentsOf: data)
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
                  let identifier = object["id"] as? NSNumber,
                  identifier.intValue == expectedID else {
                continue
            }
            return Data(line)
        }
        return nil
    }
}
