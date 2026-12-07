import Foundation

public enum NotionNoteLaunchResult: Equatable, Sendable {
    case opened
    case notConfigured
    case invalidConfiguration
    case creationFailed
    case openFailed
    case templateFailed

    public var requiresConfiguration: Bool {
        switch self {
        case .opened:
            false
        case .notConfigured, .invalidConfiguration, .creationFailed:
            true
        case .openFailed, .templateFailed:
            false
        }
    }
}

public enum NotionNoteTitleFormatter {
    public static func title(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = .autoupdatingCurrent
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "笔记 · \(formatter.string(from: date))"
    }
}

@MainActor
public final class NotionNoteLauncher {
    private let store: any NotionMeetingNotesConfigurationStoring
    private let pageCreator: any NotionNotePageCreating
    private let opener: (URL) -> Bool
    private let titleMaker: @Sendable (Date) -> String

    public init(
        store: any NotionMeetingNotesConfigurationStoring,
        pageCreator: any NotionNotePageCreating = NotionNotePageCreator(),
        opener: @escaping (URL) -> Bool,
        titleMaker: @escaping @Sendable (Date) -> String = NotionNoteTitleFormatter.title(for:)
    ) {
        self.store = store
        self.pageCreator = pageCreator
        self.opener = opener
        self.titleMaker = titleMaker
    }

    public func createAndOpenNote(
        at date: Date = Date(), calendarContext: NotionCalendarPageContext? = nil
    ) async -> NotionNoteLaunchResult {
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
