import Darwin
import Foundation

public struct CollectionConfiguration: Codable, Equatable, Sendable {
    public let apiURL: String
    public let folder: String?

    public init(apiURL: String, folder: String?) {
        self.apiURL = apiURL
        let normalizedFolder = folder?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.folder = normalizedFolder?.isEmpty == false ? normalizedFolder : nil
    }

    private enum CodingKeys: String, CodingKey {
        case apiURL
        case folder
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            apiURL: try container.decode(String.self, forKey: .apiURL),
            folder: try container.decodeIfPresent(String.self, forKey: .folder)
        )
    }
}

public protocol CollectionConfigurationStoring: Sendable {
    func load() throws -> CollectionConfiguration?
    func save(_ configuration: CollectionConfiguration) throws
    func clear() throws
}

public enum CollectionConfigurationStoreError: Error, Equatable, Sendable {
    case insecurePath
    case invalidConfiguration
    case ioFailure
}

/// Stores the collection endpoint in Nexus-owned application support only.
/// The caller supplies the Application Support directory, never a direct file path.
public struct FileCollectionConfigurationStore: CollectionConfigurationStoring, Sendable {
    private let directoryName: String
    private static let fileName = "collection.json"

    private let applicationSupportRoot: URL
    private let expectedUserID: uid_t

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        expectedUserID: uid_t = getuid(),
        edition: NexusEdition = .current
    ) {
        self.directoryName = edition.dataDirectoryName
        self.applicationSupportRoot = applicationSupportRoot
        self.expectedUserID = expectedUserID
    }

    public func load() throws -> CollectionConfiguration? {
        guard let directoryDescriptor = try openDirectory(createIfMissing: false) else { return nil }
        defer { close(directoryDescriptor) }

        let fileDescriptor: Int32
        do {
            fileDescriptor = try openExistingFile(in: directoryDescriptor)
        } catch CollectionConfigurationStoreError.ioFailure where errno == ENOENT {
            return nil
        }
        defer { close(fileDescriptor) }

        let data = try readAll(from: fileDescriptor)
        return try decode(data)
    }

    public func save(_ configuration: CollectionConfiguration) throws {
        guard let directoryDescriptor = try openDirectory(createIfMissing: true) else {
            throw CollectionConfigurationStoreError.ioFailure
        }
        defer { close(directoryDescriptor) }

        try validateExistingFileIfPresent(in: directoryDescriptor)
        let data: Data
        do {
            data = try JSONEncoder().encode(configuration)
        } catch {
            throw CollectionConfigurationStoreError.invalidConfiguration
        }

        let temporaryName = ".collection-\(UUID().uuidString).tmp"
        let fileDescriptor = openat(
            directoryDescriptor,
            temporaryName,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,
            0o600
        )
        guard fileDescriptor >= 0 else { throw CollectionConfigurationStoreError.ioFailure }
        var shouldRemoveTemporary = true
        defer {
            close(fileDescriptor)
            if shouldRemoveTemporary { _ = unlinkat(directoryDescriptor, temporaryName, 0) }
        }

        do {
            guard fchmod(fileDescriptor, 0o600) == 0 else { throw CollectionConfigurationStoreError.ioFailure }
            try validateFileDescriptor(fileDescriptor)
            try write(data, to: fileDescriptor)
            guard fsync(fileDescriptor) == 0 else { throw CollectionConfigurationStoreError.ioFailure }
            guard renameat(directoryDescriptor, temporaryName, directoryDescriptor, Self.fileName) == 0 else {
                throw CollectionConfigurationStoreError.ioFailure
            }
            guard fsync(directoryDescriptor) == 0 else { throw CollectionConfigurationStoreError.ioFailure }
            shouldRemoveTemporary = false
        } catch let error as CollectionConfigurationStoreError {
            throw error
        } catch {
            throw CollectionConfigurationStoreError.ioFailure
        }
    }

    public func clear() throws {
        guard let directoryDescriptor = try openDirectory(createIfMissing: false) else { return }
        defer { close(directoryDescriptor) }

        do {
            try validateExistingFileIfPresent(in: directoryDescriptor)
        } catch CollectionConfigurationStoreError.ioFailure where errno == ENOENT {
            return
        }
        guard unlinkat(directoryDescriptor, Self.fileName, 0) == 0,
              fsync(directoryDescriptor) == 0 else {
            throw CollectionConfigurationStoreError.ioFailure
        }
    }

    private func openDirectory(createIfMissing: Bool) throws -> Int32? {
        let rootDescriptor = open(applicationSupportRoot.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard rootDescriptor >= 0 else { throw CollectionConfigurationStoreError.insecurePath }
        defer { close(rootDescriptor) }

        var rootInfo = stat()
        guard fstat(rootDescriptor, &rootInfo) == 0,
              (rootInfo.st_mode & S_IFMT) == S_IFDIR,
              rootInfo.st_uid == expectedUserID else {
            throw CollectionConfigurationStoreError.insecurePath
        }

        let descriptor = openat(rootDescriptor, directoryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        if descriptor >= 0 {
            do {
                try validateDirectoryDescriptor(descriptor)
                return descriptor
            } catch {
                close(descriptor)
                throw error
            }
        }

        guard createIfMissing, errno == ENOENT else {
            if errno == ENOENT { return nil }
            throw CollectionConfigurationStoreError.insecurePath
        }
        guard mkdirat(rootDescriptor, directoryName, 0o700) == 0 || errno == EEXIST else {
            throw CollectionConfigurationStoreError.ioFailure
        }
        let createdDescriptor = openat(rootDescriptor, directoryName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard createdDescriptor >= 0 else { throw CollectionConfigurationStoreError.insecurePath }
        do {
            try validateDirectoryDescriptor(createdDescriptor)
            return createdDescriptor
        } catch {
            close(createdDescriptor)
            throw error
        }
    }

    private func openExistingFile(in directoryDescriptor: Int32) throws -> Int32 {
        let descriptor = openat(directoryDescriptor, Self.fileName, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw CollectionConfigurationStoreError.ioFailure }
        do {
            try validateFileDescriptor(descriptor)
            return descriptor
        } catch {
            close(descriptor)
            throw error
        }
    }

    private func validateExistingFileIfPresent(in directoryDescriptor: Int32) throws {
        let descriptor: Int32
        do {
            descriptor = try openExistingFile(in: directoryDescriptor)
        } catch CollectionConfigurationStoreError.ioFailure where errno == ENOENT {
            return
        }
        close(descriptor)
    }

    private func validateDirectoryDescriptor(_ descriptor: Int32) throws {
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == expectedUserID,
              (info.st_mode & 0o777) == 0o700 else {
            throw CollectionConfigurationStoreError.insecurePath
        }
    }

    private func validateFileDescriptor(_ descriptor: Int32) throws {
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == expectedUserID,
              info.st_nlink == 1,
              (info.st_mode & 0o777) == 0o600 else {
            throw CollectionConfigurationStoreError.insecurePath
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
                throw CollectionConfigurationStoreError.ioFailure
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
                    throw CollectionConfigurationStoreError.ioFailure
                }
            }
        }
    }

    private func decode(_ data: Data) throws -> CollectionConfiguration {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let values = object as? [String: Any],
              Set(values.keys).isSubset(of: ["apiURL", "folder"]),
              values["apiURL"] is String,
              values["folder"] == nil || values["folder"] is String || values["folder"] is NSNull else {
            throw CollectionConfigurationStoreError.invalidConfiguration
        }
        do {
            return try JSONDecoder().decode(CollectionConfiguration.self, from: data)
        } catch {
            throw CollectionConfigurationStoreError.invalidConfiguration
        }
    }
}
