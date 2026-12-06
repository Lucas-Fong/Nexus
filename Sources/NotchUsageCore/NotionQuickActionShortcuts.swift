import Foundation

public enum NotionQuickActionShortcutTarget: String, CaseIterable, Equatable, Hashable, Sendable {
    case meetingRecord
    case note

    /// A compact source label shared by the Notch quick-action section.
    public static let sectionTitle = "Notion"

    /// Keeps action buttons scannable; the surrounding section already identifies Notion.
    public var cardActionTitle: String {
        switch self {
        case .meetingRecord:
            "会议纪要"
        case .note:
            "新建笔记"
        }
    }
}

/// Keeps shortcut edits scoped to the quick action whose recorder has focus.
public struct NotionQuickActionShortcuts: Equatable, Sendable {
    public var meetingRecord: NotionMeetingNotesShortcut
    public var note: NotionMeetingNotesShortcut

    public init(
        meetingRecord: NotionMeetingNotesShortcut,
        note: NotionMeetingNotesShortcut
    ) {
        self.meetingRecord = meetingRecord
        self.note = note
    }

    public func value(for target: NotionQuickActionShortcutTarget) -> NotionMeetingNotesShortcut {
        switch target {
        case .meetingRecord:
            meetingRecord
        case .note:
            note
        }
    }

    public mutating func update(
        _ shortcut: NotionMeetingNotesShortcut,
        for target: NotionQuickActionShortcutTarget
    ) {
        switch target {
        case .meetingRecord:
            meetingRecord = shortcut
        case .note:
            note = shortcut
        }
    }
}
