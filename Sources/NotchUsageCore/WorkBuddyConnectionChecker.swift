import Darwin
import Foundation

public enum WorkBuddyConnectionStatus: Equatable, Sendable {
    case available(version: String)
    case unavailable(message: String)
}

public enum WorkBuddyConnectionError: Error, Equatable, Sendable {
    case cliNotFound
    case processFailed
    case timedOut
    case invalidResponse
}

public struct WorkBuddyConnectionChecker: Sendable {
    private let executablePath: String?
    private let timeout: TimeInterval
    private let processEnvironment: [String: String]
    private let versionReader: @Sendable (String, TimeInterval, [String: String]) throws -> String

    public init(
        executablePath: String? = nil,
        timeout: TimeInterval = 3,
        processEnvironment: [String: String]? = nil,
        versionReader: (@Sendable (String, TimeInterval, [String: String]) throws -> String)? = nil
    ) {
        self.executablePath = executablePath
        self.timeout = timeout
        self.processEnvironment = processEnvironment ?? LocalCLIEnvironment.resolved()
        self.versionReader = versionReader ?? Self.readVersion
    }

    public func check() async -> WorkBuddyConnectionStatus {
        guard let executablePath = executablePath ?? WorkBuddyExecutableLocator.locate() else {
            return .unavailable(message: Self.failureMessage(for: .cliNotFound))
        }

        do {
            let version = try await Task.detached(priority: .utility) {
                try versionReader(executablePath, timeout, processEnvironment)
            }.value
            let normalizedVersion = version.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedVersion.isEmpty else {
                return .unavailable(message: Self.failureMessage(for: .invalidResponse))
            }
            return .available(version: normalizedVersion)
        } catch let error as WorkBuddyConnectionError {
            return .unavailable(message: Self.failureMessage(for: error))
        } catch {
            return .unavailable(message: Self.failureMessage(for: .processFailed))
        }
    }

    private static func readVersion(
        executablePath: String,
        timeout: TimeInterval,
        processEnvironment: [String: String]
    ) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["--version"]
        process.environment = processEnvironment
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw WorkBuddyConnectionError.processFailed
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }

        if process.isRunning {
            terminateAndWait(for: process)
            throw WorkBuddyConnectionError.timedOut
        }

        defer { output.fileHandleForReading.closeFile() }
        guard process.terminationStatus == 0 else {
            throw WorkBuddyConnectionError.processFailed
        }
        guard let output = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) else {
            throw WorkBuddyConnectionError.invalidResponse
        }
        return output
    }

    private static func failureMessage(for error: WorkBuddyConnectionError) -> String {
        switch error {
        case .cliNotFound:
            "未找到 CodeBuddy CLI"
        case .processFailed:
            "CodeBuddy CLI 未响应"
        case .timedOut:
            "CodeBuddy CLI 状态检查超时"
        case .invalidResponse:
            "CodeBuddy CLI 返回无效版本"
        }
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

public enum WorkBuddyExecutableLocator {
    public static func locate() -> String? {
        preferredPath(
            environment: ProcessInfo.processInfo.environment,
            candidates: defaultCandidates,
            isExecutable: FileManager.default.isExecutableFile(atPath:)
        )
    }

    public static func preferredPath(
        environment: [String: String],
        candidates: [String],
        isExecutable: (String) -> Bool
    ) -> String? {
        let overrides = ["WORKBUDDY_BIN", "WORKBUDDY_CLI_PATH"].compactMap { environment[$0] }
        return (overrides + candidates).first(where: isExecutable)
    }

    private static var defaultCandidates: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let installRoot = "\(home)/.local/share/workbuddy-local/cli"
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: installRoot)) ?? []
        let local = versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map {
            "\(installRoot)/\($0)/node_modules/.bin/codebuddy"
        }
        return local + [
            "\(home)/.local/bin/codebuddy",
            "/opt/homebrew/bin/codebuddy",
            "/usr/local/bin/codebuddy",
            "/Applications/WorkBuddy.app/Contents/Resources/app.asar.unpacked/cli/bin/codebuddy",
            "\(home)/Applications/WorkBuddy.app/Contents/Resources/app.asar.unpacked/cli/bin/codebuddy"
        ]
    }
}
