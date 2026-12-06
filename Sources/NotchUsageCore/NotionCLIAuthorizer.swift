import Foundation

public enum NotionCLICommand: Equatable, Sendable {
    case login
    case readToken

    fileprivate var arguments: [String] {
        switch self {
        case .login: ["login"]
        case .readToken: ["auth", "token"]
        }
    }

    fileprivate var timeout: TimeInterval {
        switch self {
        case .login: 300
        case .readToken: 20
        }
    }
}

public enum NotionCLIProcessRunnerError: Error, Equatable, Sendable {
    case launchFailed
    case timedOut
    case failedExit
}

public protocol NotionCLIProcessRunning: Sendable {
    func run(_ command: NotionCLICommand) async throws -> Data
}

public enum NotionCLIAuthorizerError: Error, Equatable, Sendable {
    case loginFailed
    case tokenReadFailed
    case missingToken
}

public protocol NotionCLIAuthorizing: Sendable {
    func authorize() async throws -> String
}

/// Starts the official Notion CLI login only after an explicit UI action. Command output is
/// retained in memory only long enough to retrieve the token and is never propagated to UI.
public struct NotionCLIAuthorizer: NotionCLIAuthorizing, Sendable {
    private let runner: any NotionCLIProcessRunning

    public init(runner: any NotionCLIProcessRunning = FoundationNotionCLIProcessRunner()) {
        self.runner = runner
    }

    public func authorize() async throws -> String {
        do {
            _ = try await runner.run(.login)
        } catch {
            throw NotionCLIAuthorizerError.loginFailed
        }
        let data: Data
        do {
            data = try await runner.run(.readToken)
        } catch {
            throw NotionCLIAuthorizerError.tokenReadFailed
        }
        guard let token = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty,
              !token.contains(where: { $0.isWhitespace }) else {
            throw NotionCLIAuthorizerError.missingToken
        }
        return token
    }
}

public struct FoundationNotionCLIProcessRunner: NotionCLIProcessRunning, Sendable {
    private let executablePath: String
    private let environment: [String: String]

    public init(
        executablePath: String? = nil,
        environment: [String: String] = LocalCLIEnvironment.resolved(),
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) {
        self.executablePath = executablePath ?? Self.locateExecutable(
            environment: environment,
            homeDirectory: homeDirectory
        )
        var securedEnvironment = environment
        securedEnvironment["NOTION_KEYRING"] = "0"
        self.environment = securedEnvironment
    }

    private static func locateExecutable(
        environment: [String: String],
        homeDirectory: String
    ) -> String {
        let fileManager = FileManager.default
        let explicitPath = environment["NOTION_CLI_BIN"]
        let pathEntries = environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        let candidates = [
            explicitPath,
            "\(homeDirectory)/.local/bin/ntn",
            "\(homeDirectory)/bin/ntn",
            "/opt/homebrew/bin/ntn",
            "/usr/local/bin/ntn"
        ].compactMap { $0 } + pathEntries.map { "\($0)/ntn" }

        return candidates.first(where: { fileManager.isExecutableFile(atPath: $0) })
            ?? "ntn"
    }

    public func run(_ command: NotionCLICommand) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try Self.runSynchronously(
                        executablePath: executablePath,
                        environment: environment,
                        command: command
                    ))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func runSynchronously(
        executablePath: String,
        environment: [String: String],
        command: NotionCLICommand
    ) throws -> Data {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = command.arguments
        process.environment = environment
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw NotionCLIProcessRunnerError.launchFailed
        }
        let deadline = Date().addingTimeInterval(command.timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            terminateAndWait(process)
            throw NotionCLIProcessRunnerError.timedOut
        }
        guard process.terminationStatus == 0 else {
            throw NotionCLIProcessRunnerError.failedExit
        }
        defer { output.fileHandleForReading.closeFile() }
        return output.fileHandleForReading.readDataToEndOfFile()
    }

    private static func terminateAndWait(_ process: Process) {
        process.terminate()
        let deadline = Date().addingTimeInterval(0.25)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
    }
}
