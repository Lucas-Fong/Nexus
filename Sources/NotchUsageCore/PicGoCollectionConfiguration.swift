import Darwin
import Foundation

public struct PicGoCollectionConfiguration: Codable, Equatable, Sendable {
    public let isEnabled: Bool
    public let github: PicGoGitHubConfiguration

    public init(isEnabled: Bool, github: PicGoGitHubConfiguration) {
        self.isEnabled = isEnabled
        self.github = github
    }

    public static let disabled = Self(isEnabled: false, github: .empty)
}

public struct FilePicGoCollectionConfigurationStore: Sendable {
    private let file: NexusPrivateJSONFile
    private let legacyFile: NexusPrivateJSONFile

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        expectedUserID: uid_t = getuid()
    ) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "picgo-collection.json", expectedUserID: expectedUserID)
        legacyFile = .init(applicationSupportRoot: applicationSupportRoot, fileName: "notion-collection.json", expectedUserID: expectedUserID)
    }

    public func load() throws -> PicGoCollectionConfiguration {
        if let data = try file.load() {
            return try JSONDecoder().decode(PicGoCollectionConfiguration.self, from: data)
        }
        try migrateLegacyConfiguration()
        guard let data = try file.load() else { return .disabled }
        return try JSONDecoder().decode(PicGoCollectionConfiguration.self, from: data)
    }

    public func save(_ configuration: PicGoCollectionConfiguration) throws {
        guard !configuration.isEnabled || configuration.github.isValid else {
            throw PicGoGitHubConfigurationError.invalidConfiguration
        }
        try migrateLegacyConfiguration()
        try file.save(JSONEncoder().encode(configuration))
    }

    public func clear() throws {
        try migrateLegacyConfiguration()
        try file.clear()
    }

    // Preserve the old settings before removing them. An existing standalone file wins
    // if the previous migration was interrupted after writing it.
    func migrateLegacyConfiguration() throws {
        guard let data = try legacyFile.load(),
              var settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let legacy = settings.removeValue(forKey: "picGo") else { return }

        if try file.load() == nil,
           let data = try? JSONSerialization.data(withJSONObject: legacy, options: [.fragmentsAllowed]),
           let github = try? JSONDecoder().decode(PicGoGitHubConfiguration.self, from: data),
           github.hasInput {
            let configuration = PicGoCollectionConfiguration(isEnabled: github.isValid, github: github)
            try file.save(JSONEncoder().encode(configuration))
        }
        try legacyFile.save(JSONSerialization.data(withJSONObject: settings))
    }
}
