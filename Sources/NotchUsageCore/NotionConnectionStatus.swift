import Foundation

/// The Notch only needs to distinguish an actionable Notion setup from one
/// that still needs configuration. It never performs a network request while
/// rendering the status point.
public enum NotionConnectionStatus: Equatable, Sendable {
    case unavailable
    case connected

    public init(
        collectionConfiguration: NotionCollectionConfiguration?,
        meetingNotesConfiguration: NotionMeetingNotesConfiguration,
        noteConfiguration: NotionMeetingNotesConfiguration? = nil
    ) {
        self = collectionConfiguration?.isReady == true || meetingNotesConfiguration.isReady || noteConfiguration?.isReady == true
            ? .connected
            : .unavailable
    }

    public var isConnected: Bool {
        self == .connected
    }
}
