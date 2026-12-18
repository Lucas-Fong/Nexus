import Foundation

public enum CollectionDestination: String, Codable, CaseIterable, Equatable, Sendable {
    case disabled
    case cubox
    case notion
    case obsidian
    case feishu

    public func acceptsDrop(cuboxConfigured: Bool, notionConfigured: Bool, feishuConfigured: Bool = false, obsidianConfigured: Bool = false) -> Bool {
        switch self {
        case .disabled:
            false
        case .cubox:
            cuboxConfigured
        case .notion:
            notionConfigured
        case .obsidian:
            obsidianConfigured
        case .feishu:
            feishuConfigured
        }
    }
}

public protocol CollectionDestinationStoring: Sendable {
    func load() throws -> CollectionDestination
    func select(_ destination: CollectionDestination) throws
    func disable() throws
}

public enum CollectionDestinationStoreError: Error, Equatable, Sendable {
    case insecurePath
    case invalidConfiguration
    case ioFailure
}

/// Stores the active collection target independently from each target's credentials.
public struct FileCollectionDestinationStore: CollectionDestinationStoring, Sendable {
    private let file: NexusPrivateJSONFile

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        expectedUserID: uid_t = getuid(),
        edition: NexusEdition = .current
    ) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "collection-destination.json",
                     expectedUserID: expectedUserID, edition: edition)
    }

    public func load() throws -> CollectionDestination {
        let data: Data?
        do {
            data = try file.load()
        } catch {
            throw mapped(error)
        }
        guard let data else { return .disabled }
        guard let destination = try? JSONDecoder().decode(CollectionDestination.self, from: data) else {
            throw CollectionDestinationStoreError.invalidConfiguration
        }
        return destination
    }

    public func select(_ destination: CollectionDestination) throws {
        if destination == .disabled {
            try disable()
            return
        }
        do {
            try file.save(JSONEncoder().encode(destination))
        } catch {
            throw mapped(error)
        }
    }

    public func disable() throws {
        do {
            try file.clear()
        } catch {
            throw mapped(error)
        }
    }

    private func mapped(_ error: Error) -> CollectionDestinationStoreError {
        guard let error = error as? NexusPrivateJSONFileError else { return .ioFailure }
        return switch error {
        case .insecurePath: .insecurePath
        case .ioFailure: .ioFailure
        }
    }
}
