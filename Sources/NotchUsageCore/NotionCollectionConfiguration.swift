import Darwin
import Foundation

public struct NotionCollectionConfiguration: Codable, Equatable, Sendable {
    public let token: String
    public let dataSourceID: String
    public let titleProperty: String
    public let linkProperty: String
    public let originalLinkProperty: String
    public let dataSourceTitle: String

    public init(
        token: String,
        dataSourceID: String,
        titleProperty: String,
        linkProperty: String,
        originalLinkProperty: String,
        dataSourceTitle: String = ""
    ) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.dataSourceID = Self.dataSourceID(from: dataSourceID) ?? dataSourceID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.titleProperty = titleProperty.trimmingCharacters(in: .whitespacesAndNewlines)
        self.linkProperty = linkProperty.trimmingCharacters(in: .whitespacesAndNewlines)
        self.originalLinkProperty = originalLinkProperty.trimmingCharacters(in: .whitespacesAndNewlines)
        self.dataSourceTitle = dataSourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var hasNotionTarget: Bool {
        Self.dataSourceID(from: dataSourceID) != nil && !titleProperty.isEmpty && !linkProperty.isEmpty
    }

    public var isReady: Bool {
        !token.isEmpty && hasNotionTarget
    }

    public var isValid: Bool { isReady }

    public var isPersistable: Bool {
        !token.isEmpty || hasNotionTarget
    }

    private enum CodingKeys: String, CodingKey {
        case token, dataSourceID, titleProperty, linkProperty, originalLinkProperty, dataSourceTitle
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            token: try container.decodeIfPresent(String.self, forKey: .token) ?? "",
            dataSourceID: try container.decodeIfPresent(String.self, forKey: .dataSourceID) ?? "",
            titleProperty: try container.decodeIfPresent(String.self, forKey: .titleProperty) ?? "",
            linkProperty: try container.decodeIfPresent(String.self, forKey: .linkProperty) ?? "",
            originalLinkProperty: try container.decodeIfPresent(String.self, forKey: .originalLinkProperty) ?? "",
            dataSourceTitle: try container.decodeIfPresent(String.self, forKey: .dataSourceTitle) ?? ""
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(token, forKey: .token)
        try container.encode(dataSourceID, forKey: .dataSourceID)
        try container.encode(titleProperty, forKey: .titleProperty)
        try container.encode(linkProperty, forKey: .linkProperty)
        try container.encode(originalLinkProperty, forKey: .originalLinkProperty)
        if !dataSourceTitle.isEmpty { try container.encode(dataSourceTitle, forKey: .dataSourceTitle) }
    }

    public static func dataSourceID(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let identifier = UUID(uuidString: trimmed) {
            return identifier.uuidString.lowercased()
        }
        guard let range = trimmed.range(of: "[0-9A-Fa-f]{32}", options: .regularExpression) else {
            return nil
        }
        let compact = String(trimmed[range])
        let parts = [
            String(compact.prefix(8)),
            String(compact.dropFirst(8).prefix(4)),
            String(compact.dropFirst(12).prefix(4)),
            String(compact.dropFirst(16).prefix(4)),
            String(compact.dropFirst(20))
        ]
        return UUID(uuidString: parts.joined(separator: "-"))?.uuidString.lowercased()
    }
}

public protocol NotionCollectionConfigurationStoring: Sendable {
    func load() throws -> NotionCollectionConfiguration?
    func save(_ configuration: NotionCollectionConfiguration) throws
    func clear() throws
}

public enum NotionCollectionConfigurationStoreError: Error, Equatable, Sendable {
    case insecurePath
    case invalidConfiguration
    case ioFailure
}

public struct FileNotionCollectionConfigurationStore: NotionCollectionConfigurationStoring, Sendable {
    private let file: NexusPrivateJSONFile
    private let picGoStore: FilePicGoCollectionConfigurationStore

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        expectedUserID: uid_t = getuid()
    ) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "notion-collection.json", expectedUserID: expectedUserID)
        picGoStore = .init(applicationSupportRoot: applicationSupportRoot, expectedUserID: expectedUserID)
    }

    public func load() throws -> NotionCollectionConfiguration? {
        let data: Data?
        do {
            data = try file.load()
        } catch {
            throw mapped(error)
        }
        guard let data else { return nil }
        guard let configuration = try? JSONDecoder().decode(NotionCollectionConfiguration.self, from: data) else {
            throw NotionCollectionConfigurationStoreError.invalidConfiguration
        }
        return configuration
    }

    public func save(_ configuration: NotionCollectionConfiguration) throws {
        guard configuration.isPersistable else {
            throw NotionCollectionConfigurationStoreError.invalidConfiguration
        }
        do {
            try picGoStore.migrateLegacyConfiguration()
            try file.save(JSONEncoder().encode(configuration))
        } catch {
            throw mapped(error)
        }
    }

    public func clear() throws {
        do {
            try picGoStore.migrateLegacyConfiguration()
            try file.clear()
        } catch {
            throw mapped(error)
        }
    }

    private func mapped(_ error: Error) -> NotionCollectionConfigurationStoreError {
        guard let error = error as? NexusPrivateJSONFileError else { return .ioFailure }
        return switch error {
        case .insecurePath: .insecurePath
        case .ioFailure: .ioFailure
        }
    }
}

public struct NotionCollectionConfigurationPresentation: Sendable {
    public var token = ""
    public var dataSourceID = ""
    public var titleProperty = "Name"
    public var linkProperty = "Link"
    public var originalLinkProperty = "原链接"

    private let wasConfigured: Bool
    private let hasStoredAuthorization: Bool

    public init(store: any NotionCollectionConfigurationStoring) {
        guard let configuration = try? store.load() else {
            wasConfigured = false
            hasStoredAuthorization = false
            return
        }
        wasConfigured = true
        hasStoredAuthorization = !configuration.token.isEmpty
        dataSourceID = configuration.dataSourceID
        titleProperty = configuration.titleProperty
        linkProperty = configuration.linkProperty
        originalLinkProperty = configuration.originalLinkProperty
    }

    public var isConfigured: Bool { wasConfigured }

    public var hasAuthorization: Bool {
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasStoredAuthorization
    }

    public var tokenStatus: String {
        hasAuthorization ? "Notion 已授权" : "尚未授权 Notion"
    }

    public var isReady: Bool {
        hasAuthorization && NotionCollectionConfiguration(
            token: "authorization-status-only",
            dataSourceID: dataSourceID,
            titleProperty: titleProperty,
            linkProperty: linkProperty,
            originalLinkProperty: originalLinkProperty
        ).isReady
    }

    /// A save action is always allowed in the UI. This message explains the next missing piece
    /// instead of disabling that action and stranding an in-progress configuration.
    public var saveReadinessMessage: String {
        guard hasAuthorization else { return "请先授权 Notion。" }
        guard isReady else { return "请补充 Notion 收藏位置。" }
        return "配置已完整，可以保存。"
    }
}

enum NexusPrivateJSONFileError: Error, Equatable, Sendable {
    case insecurePath
    case ioFailure
}

/// Common file primitive for Nexus-owned JSON settings. It never accepts direct file paths.
struct NexusPrivateJSONFile: Sendable {
    private let directoryName: String

    private let applicationSupportRoot: URL
    private let fileName: String
    private let expectedUserID: uid_t

    init(applicationSupportRoot: URL, fileName: String, expectedUserID: uid_t, edition: NexusEdition = .current) {
        self.directoryName = edition.dataDirectoryName
        self.applicationSupportRoot = applicationSupportRoot
        self.fileName = fileName
        self.expectedUserID = expectedUserID
    }

    var fileURL: URL {
        applicationSupportRoot
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }

    func load() throws -> Data? {
        guard let directoryDescriptor = try openDirectory(createIfMissing: false) else { return nil }
        defer { close(directoryDescriptor) }
        let fileDescriptor: Int32
        do {
            fileDescriptor = try openExistingFile(in: directoryDescriptor)
        } catch NexusPrivateJSONFileError.ioFailure where errno == ENOENT {
            return nil
        }
        defer { close(fileDescriptor) }
        return try readAll(from: fileDescriptor)
    }

    func save(_ data: Data, onlyIfMissing: Bool = false) throws {
        guard let directoryDescriptor = try openDirectory(createIfMissing: true) else {
            throw NexusPrivateJSONFileError.ioFailure
        }
        defer { close(directoryDescriptor) }

        try validateExistingFileIfPresent(in: directoryDescriptor)
        let temporaryName = ".\(fileName)-\(UUID().uuidString).tmp"
        let fileDescriptor = openat(directoryDescriptor, temporaryName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fileDescriptor >= 0 else { throw NexusPrivateJSONFileError.ioFailure }
        var removeTemporary = true
        defer {
            close(fileDescriptor)
            if removeTemporary { _ = unlinkat(directoryDescriptor, temporaryName, 0) }
        }

        do {
            guard fchmod(fileDescriptor, 0o600) == 0 else { throw NexusPrivateJSONFileError.ioFailure }
            try validateFileDescriptor(fileDescriptor)
            try write(data, to: fileDescriptor)
            guard fsync(fileDescriptor) == 0 else { throw NexusPrivateJSONFileError.ioFailure }
            let flags = onlyIfMissing ? UInt32(RENAME_EXCL) : 0
            if renameatx_np(directoryDescriptor, temporaryName, directoryDescriptor, fileName, flags) != 0 {
                if onlyIfMissing, errno == EEXIST {
                    try validateExistingFileIfPresent(in: directoryDescriptor)
                    return
                }
                throw NexusPrivateJSONFileError.ioFailure
            }
            guard fsync(directoryDescriptor) == 0 else { throw NexusPrivateJSONFileError.ioFailure }
            removeTemporary = false
        } catch let error as NexusPrivateJSONFileError {
            throw error
        } catch {
            throw NexusPrivateJSONFileError.ioFailure
        }
    }

    func clear() throws {
        guard let directoryDescriptor = try openDirectory(createIfMissing: false) else { return }
        defer { close(directoryDescriptor) }
        try validateExistingFileIfPresent(in: directoryDescriptor)
        guard unlinkat(directoryDescriptor, fileName, 0) == 0 else {
            if errno == ENOENT { return }
            throw NexusPrivateJSONFileError.ioFailure
        }
        guard fsync(directoryDescriptor) == 0 else {
            throw NexusPrivateJSONFileError.ioFailure
        }
    }

    private func openDirectory(createIfMissing: Bool) throws -> Int32? {
        let rootDescriptor = open(applicationSupportRoot.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard rootDescriptor >= 0 else { throw NexusPrivateJSONFileError.insecurePath }
        defer { close(rootDescriptor) }
        var rootInfo = stat()
        guard fstat(rootDescriptor, &rootInfo) == 0,
              (rootInfo.st_mode & S_IFMT) == S_IFDIR,
              rootInfo.st_uid == expectedUserID else {
            throw NexusPrivateJSONFileError.insecurePath
        }

        let directoryDescriptor = openat(rootDescriptor, directoryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if directoryDescriptor >= 0 {
            do {
                try validateDirectoryDescriptor(directoryDescriptor)
                return directoryDescriptor
            } catch {
                close(directoryDescriptor)
                throw error
            }
        }
        guard createIfMissing, errno == ENOENT else {
            if errno == ENOENT { return nil }
            throw NexusPrivateJSONFileError.insecurePath
        }
        guard mkdirat(rootDescriptor, directoryName, 0o700) == 0 || errno == EEXIST else {
            throw NexusPrivateJSONFileError.ioFailure
        }
        let createdDescriptor = openat(rootDescriptor, directoryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard createdDescriptor >= 0 else { throw NexusPrivateJSONFileError.insecurePath }
        do {
            try validateDirectoryDescriptor(createdDescriptor)
            return createdDescriptor
        } catch {
            close(createdDescriptor)
            throw error
        }
    }

    private func openExistingFile(in directoryDescriptor: Int32) throws -> Int32 {
        let descriptor = openat(directoryDescriptor, fileName, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw NexusPrivateJSONFileError.ioFailure }
        do {
            try validateFileDescriptor(descriptor)
            return descriptor
        } catch {
            close(descriptor)
            throw error
        }
    }

    private func validateExistingFileIfPresent(in directoryDescriptor: Int32) throws {
        do {
            let descriptor = try openExistingFile(in: directoryDescriptor)
            close(descriptor)
        } catch NexusPrivateJSONFileError.ioFailure where errno == ENOENT {
            return
        }
    }

    private func validateDirectoryDescriptor(_ descriptor: Int32) throws {
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == expectedUserID,
              (info.st_mode & 0o777) == 0o700 else {
            throw NexusPrivateJSONFileError.insecurePath
        }
    }

    private func validateFileDescriptor(_ descriptor: Int32) throws {
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == expectedUserID,
              info.st_nlink == 1,
              (info.st_mode & 0o777) == 0o600 else {
            throw NexusPrivateJSONFileError.insecurePath
        }
    }

    private func readAll(from descriptor: Int32) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
            } else if count == 0 {
                return data
            } else if errno != EINTR {
                throw NexusPrivateJSONFileError.ioFailure
            }
        }
    }

    private func write(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { bytes in
            guard let baseAddress = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(descriptor, baseAddress.advanced(by: offset), bytes.count - offset)
                if count > 0 {
                    offset += count
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    throw NexusPrivateJSONFileError.ioFailure
                }
            }
        }
    }
}
