import Darwin
import Foundation

public enum ObsidianCollectionError: LocalizedError {
    case unavailableVault, invalidFolder, cannotWrite, configurationChanged

    public var errorDescription: String? {
        switch self {
        case .unavailableVault: "无法访问 Obsidian 仓库，请选择包含 .obsidian 的仓库根目录。"
        case .invalidFolder: "请选择仓库内的普通文件夹，不能使用绝对路径、隐藏目录或符号链接。"
        case .cannotWrite: "无法写入 Obsidian，请检查文件夹权限和磁盘空间。"
        case .configurationChanged: "Obsidian 配置已变更，请重试。"
        }
    }
}

public struct ObsidianCollectionConfiguration: Codable, Equatable, Sendable {
    public let vaultPath: String
    public let folder: String

    public let noteFolder: String
    public let meetingFolder: String
    public let quickCaptureFolder: String

    public init(
        vaultPath: String, folder: String = "网页收藏",
        noteFolder: String = "笔记", meetingFolder: String = "会议纪要", quickCaptureFolder: String = "速记"
    ) {
        self.vaultPath = vaultPath
        self.folder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        self.noteFolder = noteFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        self.meetingFolder = meetingFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        self.quickCaptureFolder = quickCaptureFolder.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            vaultPath: values.decode(String.self, forKey: .vaultPath),
            folder: values.decode(String.self, forKey: .folder),
            noteFolder: values.decodeIfPresent(String.self, forKey: .noteFolder) ?? "笔记",
            meetingFolder: values.decodeIfPresent(String.self, forKey: .meetingFolder) ?? "会议纪要",
            quickCaptureFolder: values.decodeIfPresent(String.self, forKey: .quickCaptureFolder) ?? "速记"
        )
    }

    public func folder(for action: NotionQuickActionShortcutTarget) -> String {
        switch action {
        case .note: noteFolder
        case .meetingRecord: meetingFolder
        }
    }

    public func hasSameArticleDestination(as other: Self?) -> Bool {
        vaultPath == other?.vaultPath && folder == other?.folder
    }

    public var displayName: String { displayName(for: folder) }

    public func displayName(for folder: String) -> String {
        let vault = (vaultPath as NSString).lastPathComponent
        return folder.isEmpty ? vault : "\(vault) / \(folder)"
    }

    public func validate() throws {
        try validate(folder: folder)
        try validateNoteFolders()
        try validate(folder: quickCaptureFolder)
    }

    public func validateNoteFolders() throws {
        try validate(folder: noteFolder)
        try validate(folder: meetingFolder)
    }

    func validate(folder: String) throws {
        let directory = try openDirectory(folder: folder, create: false)
        close(directory)
    }

    /// Walk each component relative to the selected vault. Never follow links or
    /// recreate a missing vault, even when an external drive or iCloud is offline.
    func openDirectory(folder: String, create: Bool) throws -> Int32 {
        let components = folder.isEmpty ? [] : folder.components(separatedBy: "/")
        guard components.allSatisfy({ part in
            !part.isEmpty && !part.hasPrefix(".") && !part.contains("\\") && !part.contains(":")
                && part.rangeOfCharacter(from: .controlCharacters) == nil && part.utf8.count <= 255
        }) else { throw ObsidianCollectionError.invalidFolder }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW
        guard vaultPath.hasPrefix("/"), !vaultPath.contains("\0") else { throw ObsidianCollectionError.unavailableVault }
        var current = open(vaultPath, flags)
        guard current >= 0 else { throw ObsidianCollectionError.unavailableVault }
        do {
            let marker = openat(current, ".obsidian", flags)
            guard marker >= 0 else { throw ObsidianCollectionError.unavailableVault }
            close(marker)
            for part in components {
                var next = openat(current, part, flags)
                if next < 0 && errno == ENOENT {
                    if !create { break }
                    guard mkdirat(current, part, 0o755) == 0 || errno == EEXIST else {
                        throw ObsidianCollectionError.cannotWrite
                    }
                    next = openat(current, part, flags)
                }
                guard next >= 0 else { throw ObsidianCollectionError.invalidFolder }
                close(current)
                current = next
            }
            guard faccessat(current, ".", W_OK | X_OK, 0) == 0 else { throw ObsidianCollectionError.cannotWrite }
            return current
        } catch {
            close(current)
            throw error
        }
    }
}

public protocol ObsidianConfigurationReading: Sendable {
    func load() throws -> ObsidianCollectionConfiguration?
}

public struct FileObsidianCollectionStore: ObsidianConfigurationReading {
    private let file: NexusPrivateJSONFile
    private let registry: URL
    private let edition: NexusEdition

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        edition: NexusEdition = .current
    ) {
        self.edition = edition
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "obsidian-collection.json",
                     expectedUserID: getuid(), edition: edition)
        registry = applicationSupportRoot.appendingPathComponent("obsidian/obsidian.json")
    }

    public func initialVaultSuggestions() -> [String] {
        edition == .local ? suggestedVaults() : []
    }

    /// Discovery is only a suggestion. A new or recently opened vault must never
    /// change the user's saved destination.
    public func suggestedVaults() -> [String] {
        struct Vault: Decodable {
            let path: String
            let ts: Double?
            let open: Bool?
        }
        struct Registry: Decodable { let vaults: [String: Vault] }
        guard let data = try? Data(contentsOf: registry),
              let settings = try? JSONDecoder().decode(Registry.self, from: data) else { return [] }
        return settings.vaults.values.sorted {
            if ($0.open == true) != ($1.open == true) { return $0.open == true }
            return ($0.ts ?? 0) > ($1.ts ?? 0)
        }.map(\.path).filter { $0.hasPrefix("/") }
    }

    public func load() throws -> ObsidianCollectionConfiguration? {
        guard let data = try file.load() else { return nil }
        return try JSONDecoder().decode(ObsidianCollectionConfiguration.self, from: data)
    }

    public func save(_ configuration: ObsidianCollectionConfiguration) throws {
        try configuration.validate()
        try file.save(JSONEncoder().encode(configuration))
    }

    public func clear() throws { try file.clear() }
}
