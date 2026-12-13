import Foundation

public enum NexusUpdateStatus: Equatable, Sendable {
    case upToDate
    case updateAvailable(version: String, page: URL, hasDownload: Bool)
}

public enum NexusUpdateError: LocalizedError, Equatable, Sendable {
    case accessRequired
    case unavailable
    case invalidVersion

    public var errorDescription: String? {
        switch self {
        case .accessRequired: "Nexus 的发布记录需要 GitHub 仓库访问权限。"
        case .unavailable: "暂时无法检查更新，请稍后重试。"
        case .invalidVersion: "无法读取当前版本，请使用 Nexus 安装包中的应用。"
        }
    }
}

public struct NexusUpdateChecker: Sendable {
    public typealias Transport = @Sendable (String) async throws -> (statusCode: Int, data: Data)

    private static let project = "https://github.com/Lucas-Fong/Nexus"
    private let transport: Transport

    public init() {
        transport = GitHubNexusUpdates.fetch
    }

    public init(transport: @escaping Transport) {
        self.transport = transport
    }

    public func check(currentVersion: String) async throws -> NexusUpdateStatus {
        guard let installed = Version(currentVersion) else { throw NexusUpdateError.invalidVersion }
        let tagsResponse = try await transport("tags?per_page=100")
        if [401, 403, 404].contains(tagsResponse.statusCode) {
            throw NexusUpdateError.accessRequired
        }
        guard tagsResponse.statusCode == 200,
              let tags = try? JSONDecoder().decode([Tag].self, from: tagsResponse.data),
              let latest = tags.compactMap({ tag in
                  tag.name.hasPrefix("v") ? Version(String(tag.name.dropFirst())) : nil
              }).max()
        else { throw NexusUpdateError.unavailable }
        guard latest > installed else { return .upToDate }

        let tag = "v\(latest.text)"
        let releaseResponse = try? await transport("releases/tags/\(tag)")
        let release = releaseResponse.flatMap { response in
            response.statusCode == 200 ? try? JSONDecoder().decode(Release.self, from: response.data) : nil
        }
        let hasDownload = release?.hasDiskImage(for: tag) == true
        let page = hasDownload ? "releases/tag" : "tree"
        return .updateAvailable(
            version: latest.text, page: URL(string: "\(Self.project)/\(page)/\(tag)")!,
            hasDownload: hasDownload
        )
    }

    private struct Tag: Decodable {
        let name: String
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
        }

        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]

        func hasDiskImage(for tag: String) -> Bool {
            tag_name == tag && !draft && !prerelease && assets.contains {
                $0.state == "uploaded" && $0.name.lowercased().hasSuffix(".dmg")
            }
        }
    }

    private struct Version: Comparable {
        let text: String
        let numbers: [Int]

        init?(_ text: String) {
            let components = text.split(separator: ".", omittingEmptySubsequences: false)
            guard components.count == 3 else { return nil }
            let numbers = components.compactMap { part -> Int? in
                guard let number = Int(part), number >= 0, String(number) == part else { return nil }
                return number
            }
            guard numbers.count == 3 else { return nil }
            self.text = text
            self.numbers = numbers
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.numbers.lexicographicallyPrecedes(rhs.numbers)
        }
    }
}

private enum GitHubNexusUpdates {
    private static let repository = "repos/Lucas-Fong/Nexus/"
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()

    static func fetch(_ endpoint: String) async throws -> (statusCode: Int, data: Data) {
        let path = repository + endpoint
        var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let anonymous = try? await session.data(for: request)
        let status = (anonymous?.1 as? HTTPURLResponse)?.statusCode

        if let anonymous, let status, ![401, 403, 404].contains(status) {
            return (status, anonymous.0)
        }
        try Task.checkCancellation()
        if let authenticated = try? await Task.detached(priority: .utility, operation: {
            try fetchWithGitHubCLI(path)
        }).value {
            return authenticated
        }
        if let anonymous, let status { return (status, anonymous.0) }
        throw NexusUpdateError.unavailable
    }

    // Let the existing GitHub CLI session handle private repository access without exporting a token.
    private static func fetchWithGitHubCLI(_ path: String) throws -> (statusCode: Int, data: Data) {
        let files = FileManager.default
        var environment = LocalCLIEnvironment.resolved()
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GH_NO_UPDATE_NOTIFIER"] = "1"
        environment["GH_NO_EXTENSION_UPDATE_NOTIFIER"] = "1"

        let executable = (environment["PATH"] ?? "").split(separator: ":")
            .filter { $0.hasPrefix("/") }
            .map { "\($0)/gh" }
            .first(where: files.isExecutableFile(atPath:))
        guard let executable else { throw NexusUpdateError.accessRequired }

        let directory = files.temporaryDirectory.appendingPathComponent("nexus-update-\(UUID().uuidString)")
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("metadata")
        guard files.createFile(atPath: outputURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw NexusUpdateError.unavailable }
        let output = try FileHandle(forWritingTo: outputURL)
        defer { try? output.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["api", "--hostname", "github.com", "--include", path]
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()

        let deadline = Date().addingTimeInterval(10)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            throw NexusUpdateError.unavailable
        }

        let size = try outputURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 1_000_000 else { throw NexusUpdateError.unavailable }
        let data = try Data(contentsOf: outputURL)
        let bodyStart = data.range(of: Data("\r\n\r\n".utf8))?.upperBound
            ?? data.range(of: Data("\n\n".utf8))?.upperBound
        guard let lineEnd = data.firstIndex(of: 10),
              let bodyStart,
              let status = Int(String(decoding: data[..<lineEnd], as: UTF8.self)
                  .split(separator: " ").dropFirst().first ?? ""),
              (200..<600).contains(status)
        else { throw NexusUpdateError.unavailable }

        return (status, Data(data[bodyStart...]))
    }
}
