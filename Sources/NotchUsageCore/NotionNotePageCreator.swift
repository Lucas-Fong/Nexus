import Foundation

public typealias NotionNotePageCreating = NotionMeetingNotesPageCreating

/// Creates a page from the configured New task template in the existing Notion data source.
public struct NotionNotePageCreator: NotionNotePageCreating, Sendable {
    private let creator: NotionTemplatedPageCreator

    public init(
        transport: any NotionHTTPTransport = URLSessionNotionHTTPTransport(),
        templateResolver: (any NotionDataSourceTemplateResolving)? = nil,
        metadataCache: (any NotionPageCreationMetadataCaching)? = nil
    ) {
        creator = NotionTemplatedPageCreator(transport: transport, templateResolver: templateResolver, metadataCache: metadataCache)
    }

    public func createPage(
        configuration: NotionMeetingNotesConfiguration, title: String, calendarContext: NotionCalendarPageContext? = nil
    ) async throws -> URL {
        try await creator.createPage(configuration: configuration, title: title, purpose: .newTask,
                                     calendarContext: calendarContext)
    }

    public func createQuickCapturePage(
        _ note: QuickCaptureNote, configuration: NotionMeetingNotesConfiguration
    ) async throws -> URL {
        try await creator.createQuickCapturePage(note, configuration: configuration)
    }
}
