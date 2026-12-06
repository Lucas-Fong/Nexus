import Foundation

public enum PicGoGitHubConfigurationError: Error, Equatable, Sendable {
    case invalidConfiguration
    case encodingFailed
    case storageFailed
}

/// The GitHub uploader portion of PicGo's configuration. It is stored in Nexus's private
/// local configuration, then copied to a separate private runtime JSON file only while PicGo
/// is invoked.
public struct PicGoGitHubConfiguration: Codable, Equatable, Sendable {
    public let token: String
    public let repository: String
    public let branch: String
    public let directory: String
    public let customURL: String

    public init(token: String, repository: String, branch: String, directory: String, customURL: String) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.repository = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        self.branch = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        self.directory = Self.normalizedDirectory(directory)
        self.customURL = customURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static let empty = PicGoGitHubConfiguration(token: "", repository: "", branch: "", directory: "", customURL: "")

    public var hasInput: Bool {
        !token.isEmpty || !repository.isEmpty || !branch.isEmpty || !directory.isEmpty || !customURL.isEmpty
    }

    public var isValid: Bool {
        !token.isEmpty &&
            repository.range(of: "^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$", options: .regularExpression) != nil &&
            branch.range(of: "^[A-Za-z0-9._/-]+$", options: .regularExpression) != nil &&
            !branch.isEmpty &&
            !directory.contains("..") &&
            (customURL.isEmpty || Self.isPublicHTTPS(customURL))
    }

    public func picGoJSONData() throws -> Data {
        guard isValid else { throw PicGoGitHubConfigurationError.invalidConfiguration }
        let object: [String: Any] = [
            "picBed": [
                "current": "github",
                "github": [
                    "repo": repository,
                    "branch": branch,
                    "token": token,
                    "path": directory,
                    "customUrl": customURL
                ]
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else {
            throw PicGoGitHubConfigurationError.encodingFailed
        }
        return data
    }

    private static func normalizedDirectory(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func isPublicHTTPS(_ value: String) -> Bool {
        guard let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              components.host?.isEmpty == false,
              components.user == nil,
              components.password == nil else {
            return false
        }
        return CollectionURLValidator.source(from: "https://\(components.host ?? "")") != nil
    }
}

/// Creates the one PicGo JSON file needed by the child process. It is Nexus-owned, cannot be
/// pointed at an arbitrary path, and is deleted by the submitting scope once PicGo exits.
public struct PicGoRuntimeConfigurationStore: Sendable {
    private let file: NexusPrivateJSONFile

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        expectedUserID: uid_t = getuid()
    ) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "picgo-runtime.json", expectedUserID: expectedUserID)
    }

    public func write(_ configuration: PicGoGitHubConfiguration) throws -> URL {
        do {
            try file.save(configuration.picGoJSONData())
            return file.fileURL
        } catch let error as PicGoGitHubConfigurationError {
            throw error
        } catch {
            throw PicGoGitHubConfigurationError.storageFailed
        }
    }

    public func clear() throws {
        do {
            try file.clear()
        } catch {
            throw PicGoGitHubConfigurationError.storageFailed
        }
    }
}
