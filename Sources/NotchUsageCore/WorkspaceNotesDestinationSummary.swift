/// Only display names are needed on the feature page. Each action can have a different target.
public struct WorkspaceNotesDestinationSummary: Equatable, Sendable {
    public let service: PopupWorkspaceSettingsSection
    public let note: String?
    public let meetingRecord: String?

    public init(notionNote: NotionMeetingNotesConfiguration?, notionMeeting: NotionMeetingNotesConfiguration?) {
        service = .notion
        note = notionNote?.isReady == true ? notionNote?.dataSourceTitle : nil
        meetingRecord = notionMeeting?.isReady == true ? notionMeeting?.dataSourceTitle : nil
    }

    public init(obsidian: ObsidianCollectionConfiguration?) {
        service = .obsidian
        note = obsidian.map { $0.displayName(for: $0.noteFolder) }
        meetingRecord = obsidian.map { $0.displayName(for: $0.meetingFolder) }
    }

    public init(feishu: FeishuConfiguration?) {
        service = .feishu
        func folder(_ destination: FeishuDocumentDestination) -> String? {
            guard let feishu, feishu.documentsEnabled(for: destination) else { return nil }
            if let name = feishu.personalFolderName(for: destination), !name.isEmpty { return name }
            return "已设置文件夹"
        }
        note = folder(.note)
        meetingRecord = folder(.meetingRecord)
    }
}
