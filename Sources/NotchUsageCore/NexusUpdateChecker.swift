import Foundation

public enum NexusUpdateStatus: Equatable, Sendable {
    case upToDate
    case updateAvailable(version: String, page: URL, hasDownload: Bool)
}

public enum NexusUpdateError: LocalizedError, Equatable, Sendable {
    case accessRequired
    case unavailable
    case invalidVersion
    case localOnly
    case invalidPackage
    case installLocation
    case downloadFailed
    case installFailed
    case restartFailed

    public var errorDescription: String? {
        switch self {
        case .accessRequired: "Nexus 的发布记录需要 GitHub 仓库访问权限。"
        case .unavailable: "暂时无法检查更新，请稍后重试。"
        case .invalidVersion: "无法读取当前版本，请使用 Nexus 安装包中的应用。"
        case .localOnly: "本地测试版由本地流水线更新。"
        case .invalidPackage: "内测安装包缺失或校验失败，请检查内测发布记录。"
        case .installLocation: "请先将内测版安装至可写的「应用程序」目录，保留原文件名。"
        case .downloadFailed: "内测安装包下载失败，请检查网络和仓库访问权限。"
        case .installFailed: "未能安装内测更新，请使用内测 DMG 手动更新。"
        case .restartFailed: "无法打开新版本，已恢复原内测版。"
        }
    }
}

/// The independent beta sequence allows several approved builds of the same main version.
public struct NexusBetaVersion: Comparable, Sendable {
    fileprivate let base: NexusUpdateChecker.Version
    public let revision: Int
    public var text: String { "\(base.text)-beta.\(revision)" }
    public var diskImageName: String { "Nexus-\(text).dmg" }

    public init?(version: String, revision: String) {
        guard let base = NexusUpdateChecker.Version(version),
              let number = Int(revision), number > 0, String(number) == revision else { return nil }
        self.base = base
        self.revision = number
    }

    public init?(tag: String) {
        let parts = String(tag.dropFirst()).components(separatedBy: "-beta.")
        guard tag.hasPrefix("v"), parts.count == 2 else { return nil }
        self.init(version: parts[0], revision: parts[1])
    }

    public init?(info: [String: Any]) {
        guard info["CFBundleIdentifier"] as? String == NexusEdition.beta.bundleIdentifier,
              info["NexusEdition"] as? String == NexusEdition.beta.rawValue,
              let version = info["CFBundleShortVersionString"] as? String,
              let revision = info["NexusBetaRevision"] as? String else { return nil }
        self.init(version: version, revision: revision)
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.base == rhs.base ? lhs.revision < rhs.revision : lhs.base < rhs.base
    }
}

public struct NexusBetaUpdate: Equatable, Sendable {
    public let version: NexusBetaVersion
    public let page: URL
    let assetID: Int
    let size: Int
    let sha256: String

    public func acceptsReplacement(info: [String: Any], installed: NexusBetaVersion) -> Bool {
        version > installed && NexusBetaVersion(info: info) == version
            && info["CFBundleDisplayName"] as? String == NexusEdition.beta.displayName
            && info["CFBundlePackageType"] as? String == "APPL"
    }
}

public struct NexusUpdateChecker: Sendable {
    public typealias Transport = @Sendable (String) async throws -> (statusCode: Int, data: Data)

    private static let project = "https://github.com/Lucas-Fong/Nexus"
    private let transport: Transport
    private let edition: NexusEdition

    public init() {
        edition = .current
        transport = GitHubNexusUpdates.fetch
    }

    public init(edition: NexusEdition = .current, transport: @escaping Transport) {
        self.edition = edition
        self.transport = transport
    }

    public func checkBeta(current: NexusBetaVersion) async throws -> NexusBetaUpdate? {
        guard edition == .beta else { throw NexusUpdateError.localOnly }
        var latest: (version: NexusBetaVersion, release: Release)?
        // Releases are ordered by creation time, not version. Do not stop at the first tag.
        let pageSize = 20
        for page in 1...50 {
            try Task.checkCancellation()
            let response = try await transport("releases?per_page=\(pageSize)&page=\(page)")
            if [401, 403, 404].contains(response.statusCode) { throw NexusUpdateError.accessRequired }
            guard response.statusCode == 200,
                  let releases = try? JSONDecoder().decode([Release].self, from: response.data)
            else { throw NexusUpdateError.unavailable }
            for release in releases where release.prerelease && !release.draft {
                guard let version = NexusBetaVersion(tag: release.tag_name),
                      version > (latest?.version ?? current) else { continue }
                latest = (version, release)
            }
            if releases.count < pageSize { break }
            guard page < 50 else { throw NexusUpdateError.unavailable }
        }
        guard let (version, release) = latest else { return nil }
        let matches = release.assets.filter { $0.name == version.diskImageName && $0.state == "uploaded" }
        guard matches.count == 1, let asset = matches.first,
              let id = asset.id, id > 0, let size = asset.size, (1...2_147_483_648).contains(size),
              let digest = asset.digest, digest.hasPrefix("sha256:"),
              digest.utf8.count == 71, digest.dropFirst(7).allSatisfy(\.isHexDigit)
        else { throw NexusUpdateError.invalidPackage }
        return NexusBetaUpdate(
            version: version, page: URL(string: "\(Self.project)/releases/tag/v\(version.text)")!,
            assetID: id, size: size, sha256: String(digest.dropFirst(7)).lowercased()
        )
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
            let id: Int?
            let size: Int?
            let digest: String?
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

    fileprivate struct Version: Comparable, Sendable {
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

enum GitHubNexusUpdates {
    private static let repository = "repos/Lucas-Fong/Nexus/"
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()

    static func fetch(_ endpoint: String) async throws -> (statusCode: Int, data: Data) {
        guard NexusEdition.current == .beta else { throw NexusUpdateError.localOnly }
        guard endpoint.hasPrefix("releases?") else { throw NexusUpdateError.unavailable }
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

    static func download(_ update: NexusBetaUpdate, to destination: URL) async throws {
        // Trust only the asset ID in this repository, never a URL from a release body.
        let path = repository + "releases/assets/\(update.assetID)"
        var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 600
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200:
            try FileManager.default.moveItem(at: file, to: destination)
        case 401, 403, 404:
            try Task.checkCancellation()
            try await Task.detached(priority: .utility) {
                try runGitHubCLI(path, outputURL: destination, isAsset: true)
            }.value
        default:
            throw NexusUpdateError.downloadFailed
        }
    }

    // Let the existing GitHub CLI session handle private repository access without exporting a token.
    private static func runGitHubCLI(_ path: String, outputURL: URL, isAsset: Bool) throws {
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

        guard files.createFile(atPath: outputURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw NexusUpdateError.unavailable }
        let output = try FileHandle(forWritingTo: outputURL)
        defer { try? output.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        let options = isAsset ? ["-H", "Accept: application/octet-stream"] : ["--include"]
        process.arguments = ["api", "--hostname", "github.com"] + options + [path]
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()

        let deadline = Date().addingTimeInterval(isAsset ? 600 : 10)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            throw NexusUpdateError.unavailable
        }
        if isAsset && process.terminationStatus != 0 { throw NexusUpdateError.downloadFailed }
    }

    private static func fetchWithGitHubCLI(_ path: String) throws -> (statusCode: Int, data: Data) {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("nexus-update-\(UUID().uuidString)")
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("metadata")
        try runGitHubCLI(path, outputURL: outputURL, isAsset: false)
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
