import Darwin
import Foundation
import NotchUsageCore

@MainActor
enum CodexUsageClientProcessTests {
    static func run() async {
        await TestCase.run("client reads usage after initialize acknowledgement") {
            try await clientReadsUsageAfterInitializeAcknowledgement()
        }
        await TestCase.run("client rejects JSON-RPC error during initialization") {
            try await clientRejectsInitializationError()
        }
        await TestCase.run("client does not block on diagnostic stderr") {
            try await clientDoesNotBlockOnDiagnosticStderr()
        }
        await TestCase.run("client waits for a stubborn child to exit") {
            try await clientWaitsForStubbornChildToExit()
        }
        await TestCase.run("client passes its local CLI environment to the app server") {
            try await clientPassesLocalCLIEnvironmentToAppServer()
        }
    }

    private static func clientReadsUsageAfterInitializeAcknowledgement() async throws {
        let script = try makeAppServerScript()
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }

        let client = CodexUsageClient(executablePath: script.path, timeout: 8)
        let snapshot = try await client.fetch(now: .distantPast)

        TestCase.expectEqual(snapshot.remainingPercent, 97)
        TestCase.expectEqual(snapshot.resetCredits, 2)
        TestCase.expectEqual(snapshot.resetAt?.timeIntervalSince1970, 1_790_952_331)
    }

    private static func clientRejectsInitializationError() async throws {
        let script = try makeAppServerScript(initializationResponse: "{\"id\":1,\"error\":{\"message\":\"not logged in\"}}")
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }

        let client = CodexUsageClient(executablePath: script.path, timeout: 8)
        let didThrow: Bool
        do {
            _ = try await client.fetch(now: .distantPast)
            didThrow = false
        } catch {
            didThrow = true
        }

        TestCase.expectEqual(didThrow, true)
    }

    private static func clientDoesNotBlockOnDiagnosticStderr() async throws {
        let script = try makeAppServerScript(writeLargeStderr: true)
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }

        let client = CodexUsageClient(executablePath: script.path, timeout: 8)
        let snapshot = try await client.fetch(now: .distantPast)

        TestCase.expectEqual(snapshot.remainingPercent, 97)
    }

    private static func clientWaitsForStubbornChildToExit() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexNotchTests-\(UUID().uuidString)", isDirectory: true)
        let processIDFile = directory.appendingPathComponent("pid")
        let script = try makeAppServerScript(
            directory: directory,
            processIDFile: processIDFile,
            ignoreTermination: true
        )
        defer {
            if let text = try? String(contentsOf: processIDFile), let processID = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                _ = kill(processID, SIGKILL)
            }
            try? FileManager.default.removeItem(at: directory)
        }

        let client = CodexUsageClient(executablePath: script.path, timeout: 8)
        _ = try await client.fetch(now: .distantPast)

        guard let text = try? String(contentsOf: processIDFile),
              let processID = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        TestCase.expectEqual(kill(processID, 0) == -1 && errno == ESRCH, true)
    }

    private static func clientPassesLocalCLIEnvironmentToAppServer() async throws {
        let script = try makeAppServerScript(expectedPath: "/fixture/node-bin")
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }

        let client = CodexUsageClient(
            executablePath: script.path,
            timeout: 8,
            processEnvironment: ["PATH": "/fixture/node-bin"]
        )
        let snapshot = try await client.fetch(now: .distantPast)

        TestCase.expectEqual(snapshot.remainingPercent, 97)
    }

    private static func makeAppServerScript(
        initializationResponse: String = "{\"id\":1,\"result\":{\"platformOs\":\"macos\"}}",
        writeLargeStderr: Bool = false,
        directory: URL? = nil,
        processIDFile: URL? = nil,
        ignoreTermination: Bool = false,
        expectedPath: String? = nil
    ) throws -> URL {
        let directory = directory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexNotchTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = directory.appendingPathComponent("fake-codex")
        let processIdentifierLine = processIDFile.map { "printf '%s\\n' \"$$\" > '" + $0.path + "'" } ?? ""
        let largeStderrLine = writeLargeStderr ? "dd if=/dev/zero bs=1024 count=128 >&2 2>/dev/null" : ""
        let expectedPathLine = expectedPath.map { "[ \"$PATH\" = '\($0)' ] || exit 43" } ?? ""
        let terminationTrapLine = ignoreTermination ? "trap '' TERM" : ""
        let infiniteLoopLine = ignoreTermination ? "while :; do :; done" : ""
        let lines: [String] = [
            "#!/bin/sh",
            processIdentifierLine,
            expectedPathLine,
            "IFS= read -r initialize",
            largeStderrLine,
            "printf '%s\\n' '" + initializationResponse + "'",
            "IFS= read -r read_limit",
            "printf '%s\\n' '{\"id\":2,\"result\":{\"rateLimits\":{\"primary\":{\"usedPercent\":3,\"resetsAt\":1790952331}},\"rateLimitResetCredits\":{\"availableCount\":2}}}'",
            terminationTrapLine,
            infiniteLoopLine
        ]
        let contents = lines.joined(separator: String(UnicodeScalar(10)))
        try contents.write(to: script, atomically: true, encoding: String.Encoding.utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }
}
