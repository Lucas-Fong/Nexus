import AppKit
import NotchUsageCore
import SwiftUI

typealias CalendarInvitationReply = @MainActor (WorkspaceCalendarEvent.ParticipationStatus) async throws -> Void

@MainActor
final class CalendarEventWindowController: NSWindowController {
    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 344),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true
        )
        window.title = "日程详情"
        window.contentMinSize = NSSize(width: 365, height: 265)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) { nil }

    func show(
        _ event: WorkspaceCalendarEvent,
        provider: WorkspaceCalendarProvider,
        appearance: WorkspaceAppearance,
        localCalendarItemID: String? = nil,
        notesProvider: WorkspaceNotesProvider = .notion,
        onReply: CalendarInvitationReply? = nil,
        onCreateNotionMeetingRecord: (() -> Void)? = nil,
        onCreateNotionNote: (() -> Void)? = nil
    ) {
        guard let window else { return }
        window.contentView = NSHostingView(rootView: CalendarEventDetails(
            event: event, provider: provider, localCalendarItemID: localCalendarItemID, notesProvider: notesProvider, onReply: onReply,
            onCreateNotionMeetingRecord: onCreateNotionMeetingRecord, onCreateNotionNote: onCreateNotionNote
        ))
        WorkspaceAppearanceApplier.apply(appearance, to: window)
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }
}

private struct CalendarEventDetails: View {
    let event: WorkspaceCalendarEvent
    let provider: WorkspaceCalendarProvider
    let details: WorkspaceCalendarEventDetails
    let localCalendarItemID: String?
    let notesProvider: WorkspaceNotesProvider
    let onReply: CalendarInvitationReply?
    let onCreateNotionMeetingRecord: (() -> Void)?
    let onCreateNotionNote: (() -> Void)?
    @State private var openError: String?
    @State private var participationStatus: WorkspaceCalendarEvent.ParticipationStatus?
    @State private var isReplying = false
    @State private var replyError: String?

    init(
        event: WorkspaceCalendarEvent, provider: WorkspaceCalendarProvider, localCalendarItemID: String?,
        notesProvider: WorkspaceNotesProvider, onReply: CalendarInvitationReply?,
        onCreateNotionMeetingRecord: (() -> Void)?, onCreateNotionNote: (() -> Void)?
    ) {
        self.event = event
        self.provider = provider
        details = WorkspaceCalendarEventDetails(event: event)
        self.localCalendarItemID = localCalendarItemID
        self.notesProvider = notesProvider
        self.onReply = onReply
        self.onCreateNotionMeetingRecord = onCreateNotionMeetingRecord
        self.onCreateNotionNote = onCreateNotionNote
        _participationStatus = State(initialValue: event.participationStatus)
    }

    private var nativeMeetingURL: URL? {
        guard let url = details.nativeMeetingURL,
              let app = NSWorkspace.shared.urlForApplication(toOpen: url),
              Bundle(url: app)?.bundleIdentifier == "com.tencent.meeting" else { return nil }
        return url
    }

    private var hasCalendarActions: Bool {
        nativeMeetingURL != nil || details.meetingURL != nil || calendarURL != nil || details.attachedURL != nil
    }

    private var hasNotionActions: Bool {
        onCreateNotionMeetingRecord != nil || onCreateNotionNote != nil
    }

    private var hasInvitationResponse: Bool { onReply != nil && participationStatus != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    schedule
                    notes
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
            if hasInvitationResponse || hasCalendarActions || hasNotionActions {
                actions
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.openURL, OpenURLAction { url in
            if url == details.nativeMeetingURL {
                openMeeting()
            } else {
                open(url)
            }
            return .handled
        })
    }

    @ViewBuilder
    private var invitationResponse: some View {
        if let onReply, let participationStatus {
            if participationStatus == .needsAction {
                VStack(alignment: .leading, spacing: 8) {
                    Text("回复企微邀请").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button("接受") { reply(.accepted, using: onReply) }
                        Button("待定") { reply(.tentative, using: onReply) }
                        Button("拒绝", role: .destructive) { reply(.declined, using: onReply) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isReplying)
                    if isReplying { ProgressView("正在同步回复…").controlSize(.small) }
                    if let replyError { Text(replyError).font(.callout).foregroundStyle(.secondary) }
                }
            } else {
                let label = switch participationStatus {
                case .accepted: "已接受"
                case .tentative: "待定"
                case .declined: "已拒绝"
                case .needsAction: "待回复"
                }
                Text(label).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func reply(_ choice: WorkspaceCalendarEvent.ParticipationStatus, using action: @escaping CalendarInvitationReply) {
        guard !isReplying else { return }
        isReplying = true
        replyError = nil
        Task { @MainActor in
            defer { isReplying = false }
            do {
                try await action(choice)
                participationStatus = choice
            } catch {
                replyError = (error as? WeComCalendarReplyError)?.errorDescription ?? "企微回复暂时未能同步。"
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(event.calendarName ?? provider.title, systemImage: "calendar")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color(calendarColor: event.calendarColor) ?? Color.secondary)
            Text(event.title)
                .font(.system(size: 24, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 0) {
            detailRow("时间", value: dateRange, image: "clock")
            if let location = details.location {
                Divider().padding(.leading, 39)
                detailRow("地点", value: location, image: "mappin.circle")
            }
            if !event.attendees.isEmpty {
                Divider().padding(.leading, 39)
                detailRow("参会人", value: event.attendees.joined(separator: "、"), image: "person.2")
            } else if details.meetingURL != nil || details.nativeMeetingURL != nil {
                Divider().padding(.leading, 39)
                detailRow("参会人", value: "日历未提供名单", image: "person.2")
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5))
                .allowsHitTesting(false)
        }
    }

    private func detailRow(_ label: String, value: String, image: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: image)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 17)
                .padding(.top, 2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.body.weight(.medium))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var notes: some View {
        if details.notes != nil || details.fullInvitation != nil {
            VStack(alignment: .leading, spacing: 11) {
                if let notes = details.notes {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("备注")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                        notesText(notes)
                    }
                }
                if let invitation = details.fullInvitation {
                    DisclosureGroup("查看完整邀请") {
                        notesText(invitation)
                            .foregroundStyle(.secondary)
                            .padding(.top, 7)
                    }
                    .font(.callout)
                }
            }
        }
    }

    private func notesText(_ value: String) -> some View {
        Text(details.linkedText(value, meetingDestination: nativeMeetingURL ?? details.meetingURL))
            .font(.body)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                invitationResponse
                if let openError {
                    Label(openError, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        calendarActions
                        notionActions
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) {
                        if hasCalendarActions { HStack(spacing: 8) { calendarActions } }
                        if hasNotionActions { HStack(spacing: 8) { notionActions } }
                    }
                }
                .controlSize(.regular)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var calendarActions: some View {
        if nativeMeetingURL != nil || details.meetingURL != nil {
            Button(action: openMeeting) {
                Label(nativeMeetingURL == nil && provider != .local ? "打开入会页" : "加入会议", systemImage: "video")
            }
            .buttonStyle(.borderedProminent)
            .contextMenu {
                if let url = details.meetingURL {
                    Button("复制入会链接") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    }
                }
            }
        }
        if let calendarURL {
            Button("打开系统日历") { open(calendarURL) }
                .help("在 macOS 日历中打开这条日程")
        }
        if let url = details.attachedURL {
            Button("打开附带链接") { open(url) }
        }
    }

    @ViewBuilder
    private var notionActions: some View {
        if let onCreateNotionMeetingRecord {
            Button(action: onCreateNotionMeetingRecord) {
                Label(NotionQuickActionShortcutTarget.meetingRecord.cardActionTitle,
                      systemImage: NotionDataSourceTemplatePurpose.meetingRecord.cardSymbolName)
            }
            .help("在\(notesProvider.title)中创建会议纪要")
        }
        if let onCreateNotionNote {
            Button(action: onCreateNotionNote) {
                Label(NotionQuickActionShortcutTarget.note.cardActionTitle,
                      systemImage: NotionDataSourceTemplatePurpose.newTask.cardSymbolName)
            }
            .help("在\(notesProvider.title)中创建笔记")
        }
    }

    private var dateRange: String {
        let date = Date.FormatStyle.dateTime.month().day().weekday(.abbreviated)
        let startDay = event.start.formatted(date)
        if event.isAllDay {
            // EventKit and iCalendar represent an all-day end as exclusive.
            let lastDay = max(event.start, event.end.addingTimeInterval(-1))
            let days = Calendar.current.isDate(event.start, inSameDayAs: lastDay)
                ? startDay : "\(startDay) – \(lastDay.formatted(date))"
            return "\(days) · 全天"
        }
        let time = Date.FormatStyle.dateTime.hour().minute()
        let start = "\(startDay) \(event.start.formatted(time))"
        guard event.end > event.start else { return start }
        let endTime = event.end.formatted(time)
        let end = Calendar.current.isDate(event.start, inSameDayAs: event.end)
            ? endTime : "\(event.end.formatted(date)) \(endTime)"
        return "\(start) – \(end)"
    }

    private var calendarURL: URL? {
        guard let id = event.calendarItemID ?? localCalendarItemID else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let date = formatter.string(from: event.start)
        guard let pathID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(.init(charactersIn: "/")))
        else { return nil }
        return URL(string: "ical://ekevent/\(date)/\(pathID)?method=show&options=more")
    }

    private func open(_ url: URL) {
        openError = NSWorkspace.shared.open(url) ? nil : "暂时无法打开链接。"
    }

    private func openMeeting() {
        if let nativeMeetingURL, NSWorkspace.shared.open(nativeMeetingURL) {
            openError = nil
        } else if let meetingURL = details.meetingURL {
            open(meetingURL)
        } else {
            openError = "暂时无法打开腾讯会议。"
        }
    }
}
