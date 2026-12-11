import Foundation

public enum WorkspaceNotesProvider: String, Codable, CaseIterable, Sendable {
    case notion
    case feishu

    public var title: String { self == .notion ? "Notion" : "飞书" }
}

public struct FeishuBaseLink: Sendable {
    private let location: FeishuResourceLink
    let token: String
    let isWiki: Bool
    let tableID: String?

    public init?(_ text: String) {
        guard let location = FeishuResourceLink(text) else { return nil }
        let parts = location.path
        let tables = location.components.queryItems?.filter { $0.name == "table" } ?? []
        guard parts.count == 2, ["base", "wiki"].contains(parts[0]),
              FeishuResourceLink.isToken(parts[1]), tables.count <= 1 else { return nil }
        if let table = tables.first {
            guard let id = table.value, Self.isTableID(id) else { return nil }
        }
        self.location = location
        token = parts[1]
        isWiki = parts[0] == "wiki"
        tableID = tables.first?.value
    }

    public func url(selecting tableID: String) -> String? {
        guard Self.isTableID(tableID) else { return nil }
        var components = location.components
        components.queryItems = [.init(name: "table", value: tableID)]
        components.fragment = nil
        return components.url?.absoluteString
    }

    static func isTableID(_ id: String) -> Bool {
        FeishuResourceLink.isToken(id) && id.hasPrefix("tbl") && id.count > 3
    }
}

public struct FeishuTableLink: Sendable {
    let base: FeishuBaseLink
    public let tableID: String
    public var isWiki: Bool { base.isWiki }

    public init?(_ text: String) {
        guard let base = FeishuBaseLink(text), let id = base.tableID else { return nil }
        self.base = base
        tableID = id
    }
}

public struct FeishuFolderLink: Sendable {
    public let token: String
    let host: String

    public init?(_ text: String) {
        guard let url = FeishuResourceLink(text), url.path.count == 3,
              url.path[0] == "drive", url.path[1] == "folder",
              FeishuResourceLink.isToken(url.path[2]) else { return nil }
        token = url.path[2]
        host = url.host
    }
}

struct FeishuResourceLink {
    let components: URLComponents
    let host: String
    let path: [String]

    init?(_ text: String) {
        guard let components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "https",
              components.port == nil, components.user == nil, components.password == nil,
              let host = components.host?.lowercased(),
              host == "feishu.cn" || host.hasSuffix(".feishu.cn") else { return nil }
        self.components = components
        self.host = host
        self.path = components.percentEncodedPath.split(separator: "/").map(String.init)
    }

    static func isToken(_ token: String) -> Bool {
        (1...128).contains(token.utf8.count) && token.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 || $0 == 45
        }
    }
}

public enum FeishuTablePurpose: Sendable, Equatable {
    case collection
    case note

    public var fields: [FeishuArticleField] {
        self == .note ? [.title, .body] : FeishuArticleField.allCases
    }

    public func requires(_ field: FeishuArticleField) -> Bool {
        self == .note ? fields.contains(field) : field.required
    }
}

public enum FeishuDocumentDestination: CaseIterable, Equatable, Sendable {
    case collection
    case note
    case quickCapture
}

public struct FeishuConfiguration: Codable, Equatable, Sendable {
    public let appID: String
    public let appSecret: String
    public let tableURL: String
    public let folderURL: String
    public let collectionFolderURL: String?
    public let quickCaptureFolderURL: String?
    public let fieldMapping: FeishuFieldMapping?
    public let noteTableURL: String?
    public let noteFieldMapping: FeishuFieldMapping?
    private let personalCollectionFolderName: String?
    private let personalNoteFolderName: String?
    private let personalQuickCaptureFolderName: String?

    public init(
        appID: String, appSecret: String, tableURL: String, folderURL: String, fieldMapping: FeishuFieldMapping? = nil,
        noteTableURL: String? = nil, noteFieldMapping: FeishuFieldMapping? = nil, collectionFolderURL: String? = nil,
        personalCollectionFolderName: String? = nil, personalNoteFolderName: String? = nil,
        quickCaptureFolderURL: String? = nil, personalQuickCaptureFolderName: String? = nil
    ) {
        self.appID = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appSecret = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tableURL = tableURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.folderURL = folderURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.fieldMapping = fieldMapping
        let collectionFolder = collectionFolderURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.collectionFolderURL = collectionFolder?.isEmpty == false ? collectionFolder : nil
        let noteTable = noteTableURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.noteTableURL = noteTable.isEmpty ? nil : noteTable
        self.noteFieldMapping = noteFieldMapping
        self.personalCollectionFolderName = personalCollectionFolderName
        self.personalNoteFolderName = personalNoteFolderName
        let quickCaptureFolder = quickCaptureFolderURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.quickCaptureFolderURL = quickCaptureFolder?.isEmpty == false ? quickCaptureFolder : nil
        self.personalQuickCaptureFolderName = personalQuickCaptureFolderName
    }

    public var hasCredentials: Bool {
        appID.hasPrefix("cli_") && FeishuResourceLink.isToken(appID) && !appSecret.isEmpty
    }

    public var collectionEnabled: Bool { hasCredentials && FeishuTableLink(tableURL) != nil }
    public var notesEnabled: Bool { hasCredentials && FeishuTableLink(noteTableURL ?? "") != nil }
    public var collectionDocumentsEnabled: Bool { hasCredentials && FeishuFolderLink(collectionFolderURL ?? "") != nil }
    public var noteDocumentsEnabled: Bool { hasCredentials && FeishuFolderLink(folderURL) != nil }
    public var meetingNotesEnabled: Bool { noteDocumentsEnabled }
    public var quickCaptureDocumentsEnabled: Bool { hasCredentials && FeishuFolderLink(quickCaptureFolderURL ?? "") != nil }

    public func documentFolderURL(for destination: FeishuDocumentDestination) -> String? {
        switch destination {
        case .collection: collectionFolderURL
        case .note: folderURL
        case .quickCapture: quickCaptureFolderURL
        }
    }

    public func personalFolderName(for destination: FeishuDocumentDestination) -> String? {
        switch destination {
        case .collection: personalCollectionFolderName
        case .note: personalNoteFolderName
        case .quickCapture: personalQuickCaptureFolderName
        }
    }

    public func selectingPersonalFolder(_ folder: FeishuPersonalFolder, for destination: FeishuDocumentDestination) -> Self {
        .init(
            appID: appID, appSecret: appSecret, tableURL: tableURL,
            folderURL: destination == .note ? folder.url : folderURL, fieldMapping: fieldMapping,
            noteTableURL: noteTableURL, noteFieldMapping: noteFieldMapping,
            collectionFolderURL: destination == .collection ? folder.url : collectionFolderURL,
            personalCollectionFolderName: destination == .collection ? folder.name : personalCollectionFolderName,
            personalNoteFolderName: destination == .note ? folder.name : personalNoteFolderName,
            quickCaptureFolderURL: destination == .quickCapture ? folder.url : quickCaptureFolderURL,
            personalQuickCaptureFolderName: destination == .quickCapture ? folder.name : personalQuickCaptureFolderName
        )
    }

    public func tableURL(for purpose: FeishuTablePurpose) -> String {
        purpose == .note ? noteTableURL ?? "" : tableURL
    }

    public func fieldMapping(for purpose: FeishuTablePurpose) -> FeishuFieldMapping? {
        purpose == .note ? noteFieldMapping : fieldMapping
    }
}

public struct FileFeishuConfigurationStore: Sendable {
    private let file: NexusPrivateJSONFile

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    ) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "feishu.json", expectedUserID: getuid())
    }

    public func load() throws -> FeishuConfiguration? {
        guard let data = try file.load() else { return nil }
        return try JSONDecoder().decode(FeishuConfiguration.self, from: data)
    }

    public func save(_ configuration: FeishuConfiguration) throws {
        try file.save(JSONEncoder().encode(configuration))
    }

    public func clear() throws { try file.clear() }
}
