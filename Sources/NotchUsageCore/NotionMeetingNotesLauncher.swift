import Darwin
import Foundation

/// Configuration for creating Notion pages in a data source with a title property.
public struct NotionMeetingNotesConfiguration: Codable, Equatable, Sendable {
    public let token: String
    public let dataSourceID: String
    public let dataSourceTitle: String
    public let titleProperty: String

    public init(
        token: String = "",
        dataSourceID: String = "",
        dataSourceTitle: String = "",
        titleProperty: String = ""
    ) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.dataSourceID = NotionCollectionConfiguration.dataSourceID(from: dataSourceID)
            ?? dataSourceID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.dataSourceTitle = dataSourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.titleProperty = titleProperty.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isReady: Bool {
        !token.isEmpty &&
            NotionCollectionConfiguration.dataSourceID(from: dataSourceID) != nil &&
            !dataSourceTitle.isEmpty &&
            !titleProperty.isEmpty
    }

    /// Allows preserving a successful authorization before a target is selected, while never
    /// treating that partial state as launch-ready.
    public var isPersistable: Bool {
        !token.isEmpty ||
            !dataSourceID.isEmpty ||
            !dataSourceTitle.isEmpty ||
            !titleProperty.isEmpty
    }
}

public enum NotionMeetingNotesConfigurationStoreError: Error, Equatable, Sendable {
    case insecurePath
    case invalidConfiguration
    case ioFailure
}

public protocol NotionMeetingNotesConfigurationStoring: Sendable {
    func load() throws -> NotionMeetingNotesConfiguration
    func save(_ configuration: NotionMeetingNotesConfiguration) throws
    func clear() throws
}

public enum NotionNoteDestination: CaseIterable, Hashable, Sendable {
    case meetingRecord
    case note
    case quickCapture

    fileprivate var fileName: String {
        switch self {
        case .meetingRecord: "notion-meeting-notes.json"
        case .note: "notion-notes.json"
        case .quickCapture: "notion-quick-capture.json"
        }
    }
}

public struct FileNotionMeetingNotesConfigurationStore: NotionMeetingNotesConfigurationStoring, Sendable {
    private static let mutationLock = NSLock()
    private let destination: NotionNoteDestination
    private let file: NexusPrivateJSONFile
    private let sharedDestinationFile: NexusPrivateJSONFile?

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        expectedUserID: uid_t = getuid(),
        destination: NotionNoteDestination = .meetingRecord
    ) {
        self.destination = destination
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: destination.fileName, expectedUserID: expectedUserID)
        let sharedDestination: NotionNoteDestination? = switch destination {
        case .meetingRecord: .note
        case .note: .meetingRecord
        case .quickCapture: nil
        }
        sharedDestinationFile = sharedDestination.map {
            .init(applicationSupportRoot: applicationSupportRoot, fileName: $0.fileName, expectedUserID: expectedUserID)
        }
    }

    public func load() throws -> NotionMeetingNotesConfiguration {
        do {
            return try Self.mutationLock.withLock {
                // Old installations share the meeting file until the two destinations diverge.
                if let stored = try configuration(in: file) { return stored }
                if destination == .note, let sharedDestinationFile {
                    let legacy = try configuration(in: sharedDestinationFile)
                    return try configuration(in: file) ?? legacy ?? .init()
                }
                return .init()
            }
        } catch {
            throw mapped(error)
        }
    }

    public func save(_ configuration: NotionMeetingNotesConfiguration) throws {
        guard configuration.isPersistable else {
            throw NotionMeetingNotesConfigurationStoreError.invalidConfiguration
        }
        do {
            try Self.mutationLock.withLock {
                try preserveLegacyNoteDestination()
                try file.save(JSONEncoder().encode(configuration))
            }
        } catch {
            throw mapped(error)
        }
    }

    public func clear() throws {
        do {
            try Self.mutationLock.withLock {
                try preserveLegacyNoteDestination()
                if destination == .note {
                    // An empty file records an explicit clear so the legacy fallback stays off.
                    try file.save(JSONEncoder().encode(NotionMeetingNotesConfiguration()))
                } else {
                    try file.clear()
                }
            }
        } catch {
            throw mapped(error)
        }
    }

    private func preserveLegacyNoteDestination() throws {
        guard destination == .meetingRecord, let sharedDestinationFile,
              try sharedDestinationFile.load() == nil else { return }
        let data = try file.load()
        let legacy = data.flatMap { try? JSONDecoder().decode(NotionMeetingNotesConfiguration.self, from: $0) }
        try sharedDestinationFile.save(JSONEncoder().encode(legacy ?? .init()), onlyIfMissing: true)
    }

    private func configuration(in file: NexusPrivateJSONFile) throws -> NotionMeetingNotesConfiguration? {
        guard let data = try file.load() else { return nil }
        guard let configuration = try? JSONDecoder().decode(NotionMeetingNotesConfiguration.self, from: data) else {
            throw NotionMeetingNotesConfigurationStoreError.invalidConfiguration
        }
        return configuration
    }

    private func mapped(_ error: Error) -> NotionMeetingNotesConfigurationStoreError {
        if let error = error as? NotionMeetingNotesConfigurationStoreError { return error }
        guard let error = error as? NexusPrivateJSONFileError else { return .ioFailure }
        return switch error {
        case .insecurePath: .insecurePath
        case .ioFailure: .ioFailure
        }
    }
}

public enum NotionMeetingNotesURLValidator {
    public static func pageURL(from value: String) -> URL? {
        guard let url = URL(string: value),
              url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              !url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty,
              let host = url.host?.lowercased(),
              host == "notion.so" || host.hasSuffix(".notion.so") ||
                host == "notion.com" || host.hasSuffix(".notion.com") else {
            return nil
        }
        return url
    }
}

public enum NotionMeetingNotesLaunchResult: Equatable, Sendable {
    case opened
    case notConfigured
    case invalidConfiguration
    case creationFailed
    case openFailed
    case templateFailed

    /// The AppKit host uses this to reveal the database configuration after any failure that
    /// prevents a usable Notion page from being opened. It deliberately says nothing about
    /// recording state because Nexus never starts recording.
    public var requiresConfiguration: Bool {
        switch self {
        case .opened, .templateFailed:
            false
        case .notConfigured, .invalidConfiguration, .creationFailed, .openFailed:
            true
        }
    }
}

public enum NotionMeetingNotesTitleFormatter {
    public static func title(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = .autoupdatingCurrent
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "会议记录 · \(formatter.string(from: date))"
    }
}

@MainActor
public final class NotionMeetingNotesLauncher {
    private let store: any NotionMeetingNotesConfigurationStoring
    private let pageCreator: any NotionMeetingNotesPageCreating
    private let opener: (URL) -> Bool
    private let titleMaker: @Sendable (Date) -> String

    public init(
        store: any NotionMeetingNotesConfigurationStoring,
        pageCreator: any NotionMeetingNotesPageCreating = NotionMeetingNotesPageCreator(),
        opener: @escaping (URL) -> Bool,
        titleMaker: @escaping @Sendable (Date) -> String = NotionMeetingNotesTitleFormatter.title(for:)
    ) {
        self.store = store
        self.pageCreator = pageCreator
        self.opener = opener
        self.titleMaker = titleMaker
    }

    public func createAndOpenMeeting(
        at date: Date = Date(), calendarContext: NotionCalendarPageContext? = nil
    ) async -> NotionMeetingNotesLaunchResult {
        let configuration: NotionMeetingNotesConfiguration
        do {
            configuration = try store.load()
        } catch {
            return .invalidConfiguration
        }
        guard configuration.isReady else {
            return configuration.isPersistable ? .invalidConfiguration : .notConfigured
        }
        let pageURL: URL
        do {
            pageURL = try await pageCreator.createPage(
                configuration: configuration,
                title: calendarContext?.title ?? titleMaker(date),
                calendarContext: calendarContext
            )
        } catch NotionMeetingNotesPageCreationError.templateApplicationFailed(let pageURL) {
            _ = opener(pageURL)
            return .templateFailed
        } catch {
            return .creationFailed
        }
        guard NotionMeetingNotesURLValidator.pageURL(from: pageURL.absoluteString) != nil else {
            return .invalidConfiguration
        }
        return opener(pageURL) ? .opened : .openFailed
    }
}
