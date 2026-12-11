import Combine
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers
import NotchUsageCore

private struct CodexDroppedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .fileURL) { data in
            guard let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            return Self(url: url)
        }
    }
}

@MainActor
final class UsageCardModel: ObservableObject {
    @Published var state: LoadState = .loading(nil)
    @Published var topInset: CGFloat = 0
}

@MainActor
final class TickTickCardModel: ObservableObject {
    @Published var state: TickTickLoadState = .disconnected
    var isAddingTask = false
}

@MainActor
final class CodexDispatchModel: ObservableObject {
    @Published var directory: URL? {
        didSet {
            if oldValue != directory && !isSending { resetConversation() }
        }
    }
    @Published var replyStatus: String?
    @Published var toolbarStatus: String?
    @Published var isSending = false
    @Published var isStopping = false
    var chatControl: CodexChatControl?
    @Published var turns: [ChatModelTurn] = []
    @Published var threadID: String?
    var threadModel: String?
    @Published var draft = ""
    @Published var attachments: [URL] = []
    @Published var attachmentNotice: String?
    @Published var attachmentPickerReturnID: UUID?

    var showsAttachmentRow: Bool { !attachments.isEmpty || attachmentNotice != nil }

    func addAttachments(_ files: [URL]) {
        var updated = attachments
        var unreadable: URL?
        for file in files.map(\.standardizedFileURL) where !updated.contains(file) {
            if CodexChatAttachments.isReadableFile(file) {
                updated.append(file)
            } else {
                unreadable = file
            }
        }
        attachments = updated
        attachmentNotice = unreadable.map { "无法添加“\($0.lastPathComponent)”，请选择可读取的文件" }
    }

    var composerPresentation: CodexComposerPresentation {
        .resolve(
            replyStatus: replyStatus,
            toolbarStatus: toolbarStatus
        )
    }

    func resetConversation() {
        threadID = nil
        threadModel = nil
        turns = []
        replyStatus = nil
        toolbarStatus = nil
    }
}

@MainActor
final class CollectionStatusModel: ObservableObject {
    @Published var state: CollectionDropState = .idle
    @Published var queueProgress: CollectionQueueProgress?
    @Published var fontApplication: WorkspaceFontApplication?
}

@MainActor
final class NotionConnectionCardModel: ObservableObject {
    @Published var feishuNotesReady = false
    @Published var feishuActionStatus: String?
    @Published var status: NotionConnectionStatus = .unavailable
    @Published var noteActionStatus: String?
}

struct UsageCardView: View {
    @ObservedObject var model: UsageCardModel
    @ObservedObject var tickTickModel: TickTickCardModel
    @ObservedObject var workBuddyModel: WorkBuddyCardModel
    @ObservedObject var workBuddyConversation: ChatModelDispatchModel
    @ObservedObject var transcriptModel: ConversationTranscriptModel
    @ObservedObject var codexDispatchModel: CodexDispatchModel
    @ObservedObject var chatModelDispatchModel: ChatModelDispatchModel
    @ObservedObject var museChatModel: MuseChatModel
    @ObservedObject var dshChatModel: DSHChatModel
    @ObservedObject var dshConversation: ChatModelDispatchModel
    @ObservedObject var naviModel: ChatModelDispatchModel
    @ObservedObject var naviConversation: NaviConversation
    @ObservedObject var collectionStatusModel: CollectionStatusModel
    @ObservedObject var notionConnectionModel: NotionConnectionCardModel
    @ObservedObject var localCalendarModel: LocalCalendarModel
    @ObservedObject var weComCalendarModel: WeComCalendarModel
    @ObservedObject var weComCLICalendarModel: WeComCLICalendarModel
    @Environment(\.colorScheme) private var colorScheme
    var preferences: PopupWorkspacePreferences
    let onOpenConfiguration: () -> Void
    let onOpenCalendarSettings: () -> Void
    let onRefreshCalendar: () -> Void
    let onOpenCalendarEvent: (WorkspaceCalendarEvent, WorkspaceCalendarProvider) -> Void
    let onComplete: (TickTickTask) -> Void
    let onOpenTickTickTask: (TickTickTask) -> Void
    let onRefreshTickTick: () -> Void
    let onAdd: (String, String) -> Void
    let onCreateNotionMeetingRecord: () -> Void
    let onCreateNotionNote: () -> Void
    let onCollectClipboard: () -> Void
    let onSendCodex: (String, [URL]) async -> Bool
    let onChooseCodexAttachments: () -> Void
    let onSendChatModel: (String) -> Bool
    let onStopChatModel: () -> Void
    let onNewChatModelConversation: () -> Void
    let onOpenChatModelSettings: () -> Void
    let onOpenMuseSettings: () -> Void
    let onOpenNaviSettings: () -> Void
    let onOpenPermissionSettings: () -> Void
    let onActionTriggered: () -> Void
    let onComposerFocusChanged: (Bool) -> Void
    let onActivateChatComposer: () -> Bool
    let onCardHeightChanged: (CGFloat) -> Void
    let onTranscriptVisibilityChanged: (WorkspaceTranscriptSource?) -> Void

    @State private var draft = ""
    @State private var selectedQuickAddProjectID: String?
    @State private var chatComposerFocusRequest: WorkspaceTranscriptSource?
    @State private var codexAttachmentDropTargeted = false
    @State private var calendarNow = Date.now
    @FocusState private var composerFocused: Bool
    @State private var codexComposerFocused = false
    @FocusState private var chatModelComposerFocused: Bool
    @FocusState private var workBuddyComposerFocused: Bool
    @FocusState private var museComposerFocused: Bool
    @FocusState private var dshComposerFocused: Bool
    @FocusState private var naviComposerFocused: Bool

    init(
        model: UsageCardModel,
        tickTickModel: TickTickCardModel = TickTickCardModel(),
        workBuddyModel: WorkBuddyCardModel = WorkBuddyCardModel(),
        codexDispatchModel: CodexDispatchModel = CodexDispatchModel(),
        transcriptModel: ConversationTranscriptModel = ConversationTranscriptModel(),
        chatModelDispatchModel: ChatModelDispatchModel = ChatModelDispatchModel(),
        museChatModel: MuseChatModel = MuseChatModel(),
        dshChatModel: DSHChatModel = DSHChatModel(),
        naviConversation: NaviConversation = NaviConversation(),
        collectionStatusModel: CollectionStatusModel = CollectionStatusModel(),
        notionConnectionModel: NotionConnectionCardModel = NotionConnectionCardModel(),
        localCalendarModel: LocalCalendarModel = LocalCalendarModel(),
        weComCalendarModel: WeComCalendarModel = WeComCalendarModel(),
        weComCLICalendarModel: WeComCLICalendarModel = WeComCLICalendarModel(),
        preferences: PopupWorkspacePreferences = .default,
        onOpenConfiguration: @escaping () -> Void = {},
        onOpenCalendarSettings: @escaping () -> Void = {},
        onRefreshCalendar: @escaping () -> Void = {},
        onOpenCalendarEvent: @escaping (WorkspaceCalendarEvent, WorkspaceCalendarProvider) -> Void = { _, _ in },
        onComplete: @escaping (TickTickTask) -> Void = { _ in },
        onOpenTickTickTask: @escaping (TickTickTask) -> Void = { _ in },
        onRefreshTickTick: @escaping () -> Void = {},
        onAdd: @escaping (String, String) -> Void = { _, _ in },
        onCreateNotionMeetingRecord: @escaping () -> Void = {},
        onCreateNotionNote: @escaping () -> Void = {},
        onCollectClipboard: @escaping () -> Void = {},
        onSendCodex: @escaping (String, [URL]) async -> Bool = { _, _ in false },
        onChooseCodexAttachments: @escaping () -> Void = {},
        onSendChatModel: @escaping (String) -> Bool = { _ in false },
        onStopChatModel: @escaping () -> Void = {},
        onNewChatModelConversation: @escaping () -> Void = {},
        onOpenChatModelSettings: @escaping () -> Void = {},
        onOpenMuseSettings: @escaping () -> Void = {},
        onOpenNaviSettings: @escaping () -> Void = {},
        onOpenPermissionSettings: @escaping () -> Void = {},
        onActionTriggered: @escaping () -> Void = {},
        onComposerFocusChanged: @escaping (Bool) -> Void = { _ in },
        onActivateChatComposer: @escaping () -> Bool = { true },
        onCardHeightChanged: @escaping (CGFloat) -> Void = { _ in },
        onTranscriptVisibilityChanged: @escaping (WorkspaceTranscriptSource?) -> Void = { _ in }
    ) {
        self.model = model
        self.tickTickModel = tickTickModel
        self.workBuddyModel = workBuddyModel
        self.workBuddyConversation = workBuddyModel.conversation
        self.codexDispatchModel = codexDispatchModel
        self.transcriptModel = transcriptModel
        self.chatModelDispatchModel = chatModelDispatchModel
        self.museChatModel = museChatModel
        self.dshChatModel = dshChatModel
        self.dshConversation = dshChatModel.conversation
        self.naviConversation = naviConversation
        self.naviModel = naviConversation.model
        self.collectionStatusModel = collectionStatusModel
        self.notionConnectionModel = notionConnectionModel
        self.localCalendarModel = localCalendarModel
        self.weComCalendarModel = weComCalendarModel
        self.weComCLICalendarModel = weComCLICalendarModel
        self.preferences = preferences.normalized
        self.onOpenConfiguration = onOpenConfiguration
        self.onOpenCalendarSettings = onOpenCalendarSettings
        self.onRefreshCalendar = onRefreshCalendar
        self.onOpenCalendarEvent = onOpenCalendarEvent
        self.onComplete = onComplete
        self.onOpenTickTickTask = onOpenTickTickTask
        self.onRefreshTickTick = onRefreshTickTick
        self.onAdd = onAdd
        self.onCreateNotionMeetingRecord = onCreateNotionMeetingRecord
        self.onCreateNotionNote = onCreateNotionNote
        self.onCollectClipboard = onCollectClipboard
        self.onSendCodex = onSendCodex
        self.onChooseCodexAttachments = onChooseCodexAttachments
        self.onSendChatModel = onSendChatModel
        self.onStopChatModel = onStopChatModel
        self.onNewChatModelConversation = onNewChatModelConversation
        self.onOpenChatModelSettings = onOpenChatModelSettings
        self.onOpenMuseSettings = onOpenMuseSettings
        self.onOpenNaviSettings = onOpenNaviSettings
        self.onOpenPermissionSettings = onOpenPermissionSettings
        self.onActionTriggered = onActionTriggered
        self.onComposerFocusChanged = onComposerFocusChanged
        self.onActivateChatComposer = onActivateChatComposer
        self.onCardHeightChanged = onCardHeightChanged
        self.onTranscriptVisibilityChanged = onTranscriptVisibilityChanged
    }

    private var snapshot: UsageSnapshot? {
        model.state.snapshot
    }

    private var tickTickSnapshot: TickTickTaskSnapshot? {
        tickTickModel.state.snapshot
    }

    private var visibleTickTickTasks: [TickTickTask] {
        TickTickNotchPresentation.visibleTasks(
            for: tickTickModel.state,
            range: preferences.tickTickTaskRange,
            includesOverdue: preferences.tickTickIncludesOverdue
        )
    }

    private var tickTickMessage: String? {
        TickTickNotchPresentation.secondaryMessage(for: tickTickModel.state)
    }

    private var showsTickTickContent: Bool {
        TickTickNotchPresentation.showsTaskContent(for: tickTickModel.state)
    }

    private var showsSecondaryTickTickMessage: Bool {
        guard showsTickTickContent else { return false }
        return tickTickMessage != nil
    }

    private var usesLocalCalendar: Bool { preferences.calendarProvider == .local }
    private var tickTickFontSize: WorkspaceFontSize { preferences.fontSize(for: .tickTick) }
    private var notionFontSize: WorkspaceFontSize { preferences.fontSize(for: .notion) }
    private var calendarFontSize: WorkspaceFontSize { preferences.fontSize(for: .calendar) }

    private var calendarEvents: [WorkspaceCalendarEvent] {
        switch preferences.calendarProvider {
        case .local: localCalendarModel.events
        case .weCom: weComCalendarModel.events
        case .weComCLI: weComCLICalendarModel.events
        }
    }

    private var calendarAgenda: WorkspaceCalendarAgenda {
        WorkspaceCalendarAgenda(events: calendarEvents, now: calendarNow)
    }

    private var cardLayout: NotchCardLayout {
        NotchCardLayout.resolve(
            preferences: preferences,
            taskCount: visibleTickTickTasks.count,
            hasTickTickMessage: showsSecondaryTickTickMessage,
            showsTickTickContent: showsTickTickContent,
            hasCollectionStatus: collectionStatusModel.state.showsBottomStatus,
            calendarEventCount: calendarAgenda.count,
            showsCodexAttachmentRow: selectedConversation == .codex && codexDispatchModel.showsAttachmentRow
        )
    }

    private var cardForeground: Color {
        colorScheme == .dark ? .white : .primary
    }

    private var cardBackground: Color {
        colorScheme == .dark ? .black.opacity(0.9) : .white.opacity(0.96)
    }

    private var visibleTranscript: WorkspaceTranscriptSource? {
        guard let source = transcriptModel.source,
              preferences.canShowTranscript(source, preferred: transcriptModel.selectedChat) else { return nil }
        return source
    }

    private var selectedConversation: WorkspaceTranscriptSource? {
        preferences.activeConversation(preferred: transcriptModel.selectedChat)
    }

    var body: some View {
        let source = visibleTranscript
        let sideBySide = source != nil && transcriptModel.side != 0
        let contentWidth = sideBySide
            ? NotchCardLayout.cardWidth * 2 + NotchCardLayout.transcriptSpacing : NotchCardLayout.cardWidth
        let contentHeight = workspaceContentHeight(showTranscript: source != nil, sideBySide: sideBySide)
        GeometryReader { geometry in
            let axes: Axis.Set = [
                geometry.size.width + 1 < contentWidth ? .horizontal : [],
                geometry.size.height + 1 < contentHeight ? .vertical : []
            ]
            if axes.isEmpty {
                workspaceContent(transcriptSource: source)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView(axes) {
                    workspaceContent(transcriptSource: source)
                        .frame(width: contentWidth, height: contentHeight, alignment: .top)
                }
            }
        }
        .onAppear(perform: reportCardHeight)
        .onChange(of: cardLayout.cardHeight, perform: onCardHeightChanged)
        .onChange(of: chatModelDispatchModel.isSending) { noteReplyCompletion($0, from: .chatModel) }
        .onChange(of: codexDispatchModel.isSending) { noteReplyCompletion($0, from: .codex) }
        .onChange(of: workBuddyConversation.isSending) { noteReplyCompletion($0, from: .workBuddy) }
        .onChange(of: dshConversation.isSending) { noteReplyCompletion($0, from: .dsh) }
        .onChange(of: museChatModel.isResponding) { noteReplyCompletion($0, from: .muse) }
        .onChange(of: naviModel.isSending) { noteReplyCompletion($0, from: .navi) }
        .onChange(of: calendarEvents) { _ in calendarNow = .now }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { time in
            if preferences.calendarEnabled { calendarNow = time }
        }
    }

    private func workspaceContentHeight(showTranscript: Bool, sideBySide: Bool) -> CGFloat {
        let height = cardLayout.cardHeight + model.topInset
        guard showTranscript else { return height }
        if sideBySide {
            return max(height, transcriptModel.topInset + NotchCardLayout.transcriptHeight)
        }
        return height + NotchCardLayout.transcriptSpacing + NotchCardLayout.transcriptHeight
    }

    private func workspaceContent(transcriptSource source: WorkspaceTranscriptSource?) -> some View {
        VStack(spacing: NotchCardLayout.transcriptSpacing) {
            HStack(alignment: .top, spacing: NotchCardLayout.transcriptSpacing) {
                if let source, transcriptModel.side < 0 {
                    transcriptCard(source).padding(.top, transcriptModel.topInset)
                }
                mainCard
                if let source, transcriptModel.side > 0 {
                    transcriptCard(source).padding(.top, transcriptModel.topInset)
                }
            }
            if let source, transcriptModel.side == 0 { transcriptCard(source) }
        }
    }

    private var mainCard: some View {
        let sections = cardLayout.contentSections
        return VStack(alignment: .leading, spacing: NotchCardLayout.cardSectionSpacing) {
            if let first = preferences.workspaceCardSections.first {
                workspaceHeader(first)
            }
            ForEach(sections, id: \.self) { section in
                if section != sections.first {
                    Divider().overlay(cardForeground.opacity(0.18))
                }
                switch section {
                case .aiChat: aiChatSection
                case .tickTick: tickTickSection
                case .notion: notionSection
                case .calendar: calendarSection
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(cardForeground)
        .padding(NotchCardLayout.contentPadding)
        .padding(.top, model.topInset)
        .frame(width: NotchCardLayout.cardWidth, height: cardLayout.cardHeight + model.topInset, alignment: .topLeading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.28) : Color.black.opacity(0.2), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onChange(of: hasFocusedComposer) { onComposerFocusChanged($0) }
    }

    private var hasFocusedComposer: Bool {
        composerFocused || codexComposerFocused || chatModelComposerFocused || workBuddyComposerFocused || museComposerFocused || naviComposerFocused || dshComposerFocused
    }

    private func workspaceHeader(_ section: WorkspaceCardSection) -> some View {
        let fontSize: WorkspaceFontSize = switch section {
        case .aiChat: .standard
        case .tickTick: tickTickFontSize
        case .notion: notionFontSize
        case .calendar: calendarFontSize
        }
        return HStack {
            HStack(spacing: 4) {
                Text(section == .notion ? preferences.notesProvider.title : section.title)
                    .font(fontSize == .standard ? .headline : .system(size: fontSize.points(13), weight: .semibold))
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityAddTraits(.isHeader)
                if section == .tickTick, showsTickTickContent, tickTickSnapshot != nil {
                    Text("\(visibleTickTickTasks.count) 项")
                        .font(.system(size: fontSize.points(11)))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else if section == .calendar, calendarAgenda.count > NotchCardLayout.maximumVisibleCalendarRows {
                    Text(calendarAgenda.count.formatted())
                        .font(.system(size: fontSize.points(11)))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("共有 \(calendarAgenda.count) 条日程")
                }
            }
            .frame(width: NotchCardLayout.titleWidth(for: section), alignment: .leading)
            Spacer(minLength: 0)
            if section == .calendar, preferences.calendarProvider == .weComCLI,
               let updated = weComCLICalendarModel.lastSyncedAt {
                Text("同步 \(updated.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: fontSize.points(10)))
                    .foregroundStyle(weComCLICalendarModel.message == nil ? Color.secondary : Color.orange)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .help(cliCalendarStatus.detail)
            }
            HStack(spacing: NotchCardLayout.headerActionSpacing) {
                if section == .calendar || preferences.tickTickTasksEnabled {
                    let refreshLabel = section == .calendar ? "刷新日历" : "刷新滴答清单任务"
                    Button(action: section == .calendar ? onRefreshCalendar : onRefreshTickTick) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(cardForeground.opacity(0.78))
                            .frame(width: NotchCardLayout.headerActionWidth, height: NotchCardLayout.headerHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(refreshLabel)
                    .accessibilityLabel(refreshLabel)
                }
                workspaceStatusIndicator
                configurationButton
            }
        }
        .frame(height: NotchCardLayout.headerHeight)
    }

    private var workspaceStatusIndicator: some View {
        let statuses = preferences.workspaceCardSections.flatMap { section -> [(name: String, status: WorkspaceStatusDetail)] in
            switch section {
            case .aiChat:
                var sources = preferences.visibleConversationSources
                if preferences.showsCodexSummary { sources.append(.codex) }
                return sources.map { ($0.settingsSection.rawValue, chatStatus($0)) }
            case .tickTick:
                return [(section.title, tickTickStatus)]
            case .notion:
                return [(preferences.notesProvider.title, notionStatus)]
            case .calendar:
                let title = usesLocalCalendar ? "本地日历" : "企业微信日历"
                return [(title, calendarStatus)]
            }
        }
        let summary = WorkspaceStatus.summary(of: statuses.map(\.status.state))
        let detail = statuses.map { "\($0.name) · \($0.status.detail)" }.joined(separator: "\n")
        return Circle()
            .fill(summary.color)
            .frame(width: NotchCardLayout.headerStatusSize, height: NotchCardLayout.headerStatusSize)
            .frame(height: NotchCardLayout.headerHeight)
            .contentShape(Rectangle())
            .help(detail)
            .accessibilityLabel("工作台状态")
            .accessibilityValue(detail)
    }

    private var configurationButton: some View {
        Button {
            onActionTriggered()
            onOpenConfiguration()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(cardForeground.opacity(0.78))
                .frame(width: NotchCardLayout.headerActionWidth, height: NotchCardLayout.headerHeight, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开 Nexus 配置")
        .accessibilityLabel("打开 Nexus 配置")
    }

    @ViewBuilder
    private var calendarSection: some View {
        let agenda = calendarAgenda
        if !agenda.days.isEmpty {
            WorkspaceCalendarTimeline(agenda: agenda, now: calendarNow, fontSize: calendarFontSize) { event in
                onActionTriggered()
                onOpenCalendarEvent(event, preferences.calendarProvider)
            }
        } else {
            calendarEmptyRow
                .frame(height: NotchCardLayout.calendarRowHeight(fontSize: calendarFontSize))
        }
    }

    @ViewBuilder
    private var calendarEmptyRow: some View {
        if let title = calendarSetupTitle {
            Button(title, action: onOpenCalendarSettings)
                .buttonStyle(.link)
                .font(.system(size: calendarFontSize.points(11)))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let weComLoadingMessage = if weComCalendarModel.hasLoadedFirstDay {
                "暂未读取到今天的日程，正在补齐…"
            } else if weComCalendarModel.lastSyncedAt != nil {
                "上次同步暂无后续日程，正在更新…"
            } else {
                "正在读取企业微信日历…"
            }
            let status = usesLocalCalendar ? localCalendarModel.calendarMessage
                : weComCalendarModel.calendarMessage ?? (weComCalendarModel.isRefreshing ? weComLoadingMessage : nil)
            let emptyMessage = usesLocalCalendar ? "所选日历未来 7 天暂无日程" : "企微接口未返回后续日程"
            let display = if preferences.calendarProvider == .weComCLI {
                weComCLICalendarModel.message ?? (weComCLICalendarModel.isRefreshing ? "正在同步企微日程…" : "所选日历暂无后续日程")
            } else {
                status ?? emptyMessage
            }
            Text(display).font(.system(size: calendarFontSize.points(11))).foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var calendarSetupTitle: String? {
        if usesLocalCalendar {
            if !localCalendarModel.canRead { return "授权读取本地日历" }
            return preferences.localCalendarSourceIDs.isEmpty ? "选择本地日历" : nil
        }
        if preferences.calendarProvider == .weComCLI {
            if !weComCLICalendarModel.isConnected { return "授权企微日历" }
            return preferences.weComCLICalendarSourceID == nil ? "选择企微 CLI 日历" : nil
        }
        if weComCalendarModel.needsCredentials { return "填写企微日历同步凭证" }
        return preferences.weComCalendarSourceID == nil ? "连接企业微信日历" : nil
    }

    private var aiChatSection: some View {
        VStack(alignment: .leading, spacing: NotchCardLayout.cardSectionSpacing) {
            if let source = selectedConversation {
                groupedChat(source)
            }
            if preferences.showsCodexSummary {
                codexSummary
            }
        }
    }

    private func groupedChat(_ source: WorkspaceTranscriptSource) -> some View {
        VStack(alignment: .leading, spacing: NotchCardLayout.aiChatSpacing) {
            WorkspaceAIChatTabs(
                tabs: preferences.visibleConversationSources.map(chatTab),
                selected: source,
                onSelect: selectConversation
            )

            Group {
                switch source {
                case .codex: codexInput
                case .chatModel: chatModelComposer
                case .workBuddy: workBuddyComposer
                case .muse: museInput
                case .dsh: dshComposer
                case .navi: naviInput
                }
            }
            .task(id: chatComposerFocusRequest) { await focusRequestedChatComposer(source) }

            groupedChatToolbar(source)
        }
    }

    private func chatTab(_ source: WorkspaceTranscriptSource) -> WorkspaceAIChatTabs.Tab {
        let settings = source.settingsSection
        return .init(
            id: source,
            title: source == .dsh ? "DSH" : settings.rawValue,
            icon: settings.sidebarIcon,
            status: chatStatus(source),
            fontSize: preferences.fontSize(for: source.fontApplication)
        )
    }

    private func chatStatus(_ source: WorkspaceTranscriptSource) -> WorkspaceStatusDetail {
        let state: WorkspaceStatus
        let detail: String
        switch source {
        case .codex:
            let presentation = codexDispatchModel.composerPresentation
            let isReady = codexDispatchModel.directory != nil
            state = presentation.toolbarStatusText == nil ? (isReady ? .ready : .unconfigured) : .error
            detail = presentation.toolbarStatusText ?? presentation.transcriptStatusText
                ?? (isReady ? "可以发送消息" : "尚未配置工作目录")
        case .chatModel:
            let error = chatModelDispatchModel.errorMessage
            state = error == nil ? (chatModelDispatchModel.modelName == nil ? .unconfigured : .ready) : .error
            detail = error ?? (chatModelDispatchModel.isSending ? "正在回复…" : chatModelDispatchModel.modelName ?? "尚未配置模型")
        case .workBuddy:
            state = workBuddyConversation.errorMessage == nil ? workBuddyStatus : .error
            detail = workBuddyConversation.errorMessage ?? workBuddyModel.replyStatus ?? workBuddyModel.state.cardText
        case .dsh:
            state = dshChatModel.connectionState
            detail = dshChatModel.desktopHandoffStatus ?? dshChatModel.replyStatus ?? dshChatModel.connectionDetail
        case .muse:
            state = museStatus
            detail = museChatModel.status
        case .navi:
            state = naviModel.errorMessage != nil ? .error : naviConversation.availability == .ready ? .ready : .warning
            detail = naviNotice ?? "使用本机 Navi 对话"
        }
        if state != .error, isResponding(source) { return .init(state: .busy, detail: detail) }
        if state == .ready, transcriptModel.unreadSources.contains(source) {
            return .init(state: .unread, detail: "有未读更新 · \(detail)")
        }
        return .init(state: state, detail: detail)
    }

    private func isResponding(_ source: WorkspaceTranscriptSource) -> Bool {
        switch source {
        case .codex: codexDispatchModel.isSending
        case .chatModel: chatModelDispatchModel.isSending
        case .workBuddy: workBuddyConversation.isSending
        case .muse: museChatModel.isResponding
        case .dsh: dshConversation.isSending
        case .navi: naviModel.isSending
        }
    }

    private func hasMessages(_ source: WorkspaceTranscriptSource) -> Bool {
        switch source {
        case .codex: !codexDispatchModel.turns.isEmpty
        case .chatModel: !chatModelDispatchModel.turns.isEmpty
        case .workBuddy: !workBuddyConversation.turns.isEmpty
        case .muse: !museChatModel.transcript.messages.isEmpty
        case .dsh: !dshConversation.turns.isEmpty
        case .navi: !naviModel.turns.isEmpty
        }
    }

    private func selectConversation(_ source: WorkspaceTranscriptSource) {
        guard preferences.visibleConversationSources.contains(source) else { return }
        guard source != selectedConversation else {
            chatComposerFocusRequest = source
            return
        }
        let showTranscript = transcriptModel.unreadSources.contains(source) || isResponding(source)
            || (visibleTranscript != nil && hasMessages(source))
        codexComposerFocused = false
        chatModelComposerFocused = false
        workBuddyComposerFocused = false
        museComposerFocused = false
        dshComposerFocused = false
        naviComposerFocused = false
        transcriptModel.selectedChat = source
        transcriptModel.unreadSources.remove(source)
        onTranscriptVisibilityChanged(showTranscript ? source : nil)
        chatComposerFocusRequest = source
    }

    private func focusRequestedChatComposer(_ source: WorkspaceTranscriptSource) async {
        guard chatComposerFocusRequest == source else { return }
        await Task.yield()
        guard !Task.isCancelled, chatComposerFocusRequest == source, selectedConversation == source else { return }
        chatComposerFocusRequest = nil
        if source == .workBuddy && workBuddyConversation.modelName == nil { return }
        if source == .chatModel && chatModelDispatchModel.modelName == nil { return }
        if source == .dsh && dshConversation.modelName == nil { return }
        guard onActivateChatComposer() else { return }

        switch source {
        case .codex: codexComposerFocused = true
        case .chatModel: chatModelComposerFocused = true
        case .workBuddy: workBuddyComposerFocused = true
        case .muse: museComposerFocused = true
        case .dsh: dshComposerFocused = true
        case .navi: naviComposerFocused = true
        }
    }

    private func noteReplyCompletion(_ isResponding: Bool, from source: WorkspaceTranscriptSource) {
        guard !isResponding, source != selectedConversation, source.isEnabled(in: preferences) else { return }
        transcriptModel.unreadSources.insert(source)
    }

    private func toggleTranscript(_ source: WorkspaceTranscriptSource) {
        if visibleTranscript == source {
            onTranscriptVisibilityChanged(nil)
        } else {
            onTranscriptVisibilityChanged(source)
        }
    }

    private func groupedChatToolbar(_ source: WorkspaceTranscriptSource) -> some View {
        HStack(spacing: 8) {
            switch source {
            case .codex:
                Button(action: newCodexConversation) {
                    Label("新对话", systemImage: "square.and.pencil")
                }
                .fixedSize()
                .disabled(codexDispatchModel.isSending)
            case .chatModel:
                Button(action: onNewChatModelConversation) {
                    Label("新对话", systemImage: "square.and.pencil")
                }
                .fixedSize()
                .disabled(chatModelDispatchModel.isSending)
                if let turn = chatModelDispatchModel.turns.last, !turn.completed, !chatModelDispatchModel.isSending {
                    Button {
                        _ = onSendChatModel(turn.prompt)
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise")
                    }
                    .fixedSize()
                }
            case .workBuddy:
                Button(action: resetWorkBuddyConversation) {
                    Label("新对话", systemImage: "square.and.pencil")
                }
                .fixedSize()
                if let turn = workBuddyConversation.turns.last, !turn.completed, !workBuddyConversation.isSending {
                    Button {
                        _ = sendWorkBuddy(turn.prompt)
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise")
                    }
                    .fixedSize()
                }
            case .dsh:
                Button {
                    dshChatModel.reset()
                    if visibleTranscript == .dsh { onTranscriptVisibilityChanged(nil) }
                } label: {
                    Label("新对话", systemImage: "square.and.pencil")
                }
                .fixedSize()
                .disabled(dshConversation.isSending || dshChatModel.isOpeningDesktop)
                if let turn = dshConversation.turns.last, !turn.completed, !dshConversation.isSending {
                    Button {
                        _ = sendDSH(turn.prompt)
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise")
                    }
                    .fixedSize()
                }
            case .muse:
                EmptyView()
            case .navi:
                Button {
                    naviConversation.newConversation()
                    onTranscriptVisibilityChanged(nil)
                    chatComposerFocusRequest = .navi
                } label: {
                    Label("新对话", systemImage: "square.and.pencil")
                }
                .fixedSize()
                .disabled(naviModel.isSending)
                if naviConversation.availability == .authorizationRequired {
                    Button(action: onOpenPermissionSettings) {
                        Label("应用权限", systemImage: "hand.raised")
                    }
                    .fixedSize()
                } else {
                    Button(action: onOpenNaviSettings) {
                        Label("Navi 设置", systemImage: "gearshape")
                    }
                    .fixedSize()
                }
            }
            chatRecordButton(source)
            if source == .codex { openCodexButton }
            if source == .muse { openMuseButton }
            if source == .dsh {
                Button {
                    Task { @MainActor in
                        if await dshChatModel.continueInDesktop() { onActionTriggered() }
                    }
                } label: {
                    Label("在 DSH 继续", systemImage: "arrow.up.right.square")
                }
                .fixedSize()
                .disabled(dshChatModel.sessionID == nil || dshConversation.isSending || dshChatModel.isOpeningDesktop)
                .help(dshChatModel.desktopHandoffStatus ?? (dshChatModel.sessionID == nil
                    ? "先完成一轮 DSH 对话" : "在 DeepSeek Harness 桌面端打开当前会话"))
            }
            if source == .navi { openNaviButton }
            if source == .chatModel {
                Button(action: onOpenChatModelSettings) {
                    Label("配置模型", systemImage: "gearshape")
                }
                .fixedSize()
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain)
        .font(.system(size: preferences.fontSize(for: source.fontApplication).points(11)))
        .frame(height: NotchCardLayout.aiChatToolbarHeight)
    }

    private func chatRecordButton(_ source: WorkspaceTranscriptSource) -> some View {
        Button { toggleTranscript(source) } label: {
            Label(visibleTranscript == source ? "收起记录" : "对话记录", systemImage: "text.bubble")
        }
        .fixedSize()
    }

    private var openCodexButton: some View {
        Button(action: openCodexConversation) {
            Label("在 Codex 打开", systemImage: "arrow.up.right.square")
        }
        .fixedSize()
        .help(codexDesktopURL == nil ? "打开 Codex 桌面端" : "在 Codex 桌面端打开当前对话")
    }

    private var openNaviButton: some View {
        Button(action: openNaviDesktop) {
            Label("打开 Navi", systemImage: "arrow.up.right.square")
        }
        .fixedSize()
        .help("打开本机 Navi 桌面端")
    }

    private var openMuseButton: some View {
        Button(action: openMuseConversation) {
            Label("在 Muse 继续", systemImage: "arrow.up.right.square")
        }
        .fixedSize()
        .help("打开 Muse 主聊天")
    }

    private var codexSummary: some View {
        HStack(spacing: 8) {
            WorkspaceApplicationIconView(icon: .application(.codex), size: 16)
            Text("Codex").font(.system(size: preferences.fontSize(for: .codex).points(13), weight: .semibold))
            chatStatus(.codex).indicator
            Spacer()
            chatRecordButton(.codex)
            openCodexButton
        }
        .buttonStyle(.plain)
        .font(.system(size: preferences.fontSize(for: .codex).points(11)))
        .frame(height: NotchCardLayout.compactCodexSummaryHeight)
    }

    private var notionSection: some View {
        VStack(alignment: .leading, spacing: NotchCardLayout.cardSectionSpacing) {
            ForEach(
                NotionQuickSectionLayout.rows(hasCollectionStatus: collectionStatusModel.state.showsBottomStatus),
                id: \.self
            ) { row in
                switch row {
                case .quickActions: notionQuickNoteFooter
                case .collectionStatus: collectionStatus
                }
            }
        }
    }

    private var notionQuickNoteFooter: some View {
        HStack(spacing: 6) {
            Button {
                onCreateNotionMeetingRecord()
                onActionTriggered()
            } label: {
                notionQuickActionLabel(
                    target: .meetingRecord,
                    symbolName: NotionDataSourceTemplatePurpose.meetingRecord.cardSymbolName,
                    shortcut: preferences.notionMeetingNotesShortcut
                )
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)
            .help("在\(preferences.notesProvider.title)中创建会议纪要")

            Button {
                onCreateNotionNote()
                onActionTriggered()
            } label: {
                notionQuickActionLabel(
                    target: .note,
                    symbolName: NotionDataSourceTemplatePurpose.newTask.cardSymbolName,
                    shortcut: preferences.notionNoteShortcut
                )
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)
            .help("在\(preferences.notesProvider.title)中创建笔记")

            Button(action: onCollectClipboard) {
                Image(systemName: "doc.on.clipboard")
            }
            .buttonStyle(.borderedProminent)
            .frame(width: 32)
            .accessibilityLabel("识别剪贴板中的链接、文字或图片")
            .help("公开网页链接用于收藏。待办识别会把文字发给已配置的模型，图片原图在本机处理。")
        }
        .font(.system(size: notionFontSize.points(12), weight: .medium))
        .frame(maxWidth: .infinity, minHeight: NotchCardLayout.notionQuickNoteButtonHeight)
    }

    private func notionQuickActionLabel(
        target: NotionQuickActionShortcutTarget,
        symbolName: String,
        shortcut: NotionMeetingNotesShortcut
    ) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbolName)
            Text(target.cardActionTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Text(shortcut.compactDisplayName)
                .font(.system(size: notionFontSize.points(9), weight: .semibold, design: .rounded))
                .monospaced()
                .lineLimit(1)
                .foregroundStyle(cardForeground.opacity(0.72))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(cardForeground.opacity(0.12), in: Capsule())
        }
        .frame(maxWidth: .infinity, minHeight: NotchCardLayout.notionQuickNoteFooterHeight)
    }

    private var museInput: some View {
        MuseComposer(model: museChatModel, isFocused: $museComposerFocused, fontSize: preferences.fontSize(for: .muse),
                     onOpenSettings: onOpenMuseSettings) {
            guard museChatModel.canSend else { return }
            museChatModel.send()
            if museChatModel.sending { onTranscriptVisibilityChanged(.muse) }
        }
    }

    private var naviInput: some View {
        ChatModelComposer(
            model: naviModel,
            isFocused: $naviComposerFocused,
            onSend: { prompt in
                onTranscriptVisibilityChanged(.navi)
                return naviConversation.send(prompt)
            },
            onStop: naviConversation.stop,
            title: "Navi",
            fontSize: preferences.fontSize(for: .navi),
            inputPlaceholder: "给 Navi 发消息…",
            unavailablePlaceholder: "请打开并登录 Navi"
        )
        .onAppear(perform: naviConversation.refreshAvailability)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            naviConversation.refreshAvailability()
        }
    }

    private var naviNotice: String? {
        naviModel.errorMessage ?? naviConversation.availability.message ?? naviModel.activityMessage
    }

    @ViewBuilder
    private func transcriptCard(_ source: WorkspaceTranscriptSource) -> some View {
        let fontSize = preferences.fontSize(for: source.fontApplication)
        if source == .muse {
            MuseChatView(
                model: museChatModel,
                selectsText: $transcriptModel.selectsText,
                foreground: cardForeground,
                background: colorScheme == .dark ? Color.black : Color.white,
                status: chatStatus(.muse),
                fontSize: fontSize,
                onClose: { onTranscriptVisibilityChanged(nil) },
                onFocusTranscript: { museComposerFocused = false }
            )
            .id(source)
        } else {
            let turns: [ChatModelTurn] = switch source {
            case .codex: codexDispatchModel.turns
            case .chatModel: chatModelDispatchModel.turns
            case .workBuddy: workBuddyConversation.turns
            case .muse: []
            case .dsh: dshConversation.turns
            case .navi: naviModel.turns
            }
            ConversationTranscriptCard(
                title: source.settingsSection.rawValue,
                turns: turns,
                status: chatStatus(source),
                codexUsage: source == .codex ? snapshot : nil,
                foreground: cardForeground,
                background: cardBackground,
                fontSize: fontSize,
                selectsText: $transcriptModel.selectsText,
                notice: source == .navi ? naviNotice : nil,
                onClose: { onTranscriptVisibilityChanged(nil) },
                onFocusTranscript: {
                    codexComposerFocused = false
                    chatModelComposerFocused = false
                    workBuddyComposerFocused = false
                    dshComposerFocused = false
                    naviComposerFocused = false
                }
            )
            .id(source)
        }
    }

    private var codexDesktopURL: URL? {
        guard let id = codexDispatchModel.threadID, let uuid = UUID(uuidString: id) else { return nil }
        return URL(string: "codex://threads/\(uuid.uuidString.lowercased())")
    }

    private func openCodexConversation() {
        let workspace = NSWorkspace.shared
        let url = codexDesktopURL ?? workspace.urlForApplication(withBundleIdentifier: "com.openai.codex")
        if let url, workspace.open(url) {
            codexDispatchModel.toolbarStatus = nil
            onActionTriggered()
        } else {
            codexDispatchModel.toolbarStatus = "无法打开 Codex 桌面端"
        }
    }

    private func openNaviDesktop() {
        let workspace = NSWorkspace.shared
        guard let application = workspace.urlForApplication(withBundleIdentifier: NaviDesktopBridge.bundleIdentifier) else {
            naviConversation.refreshAvailability()
            onOpenNaviSettings()
            return
        }
        guard workspace.open(application) else {
            naviModel.errorMessage = "无法打开本机 Navi 桌面端。"
            onTranscriptVisibilityChanged(.navi)
            return
        }
        onActionTriggered()
    }

    private func openMuseConversation() {
        let chatURL = URL(string: "https://agent.meta.ai/chat")!
        let workspace = NSWorkspace.shared
        Task { @MainActor in
            if let applicationURL = workspace.urlForApplication(withBundleIdentifier: "com.meta.endo") {
                let application = try? await workspace.open(
                    [chatURL], withApplicationAt: applicationURL, configuration: .init()
                )
                if application != nil {
                    onActionTriggered()
                    return
                }
            }
            if workspace.open(chatURL) {
                onActionTriggered()
            }
        }
    }

    private var codexInput: some View {
        VStack(alignment: .leading, spacing: NotchCardLayout.aiChatSpacing) {
            if codexDispatchModel.showsAttachmentRow { codexAttachmentRow }
            codexTextInput
        }
        .contentShape(Rectangle())
        .dropDestination(for: CodexDroppedFile.self) { files, _ in
            guard !files.isEmpty else { return false }
            codexDispatchModel.addAttachments(files.map(\.url))
            chatComposerFocusRequest = .codex
            return true
        } isTargeted: { codexAttachmentDropTargeted = $0 }
        .onChange(of: codexDispatchModel.attachmentPickerReturnID) { _ in chatComposerFocusRequest = .codex }
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(Color.accentColor.opacity(codexAttachmentDropTargeted ? 0.85 : 0), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
    }

    private var codexTextInput: some View {
        let fontSize = preferences.fontSize(for: .codex).points(13)
        return composerSurface(focused: codexComposerFocused) {
            Button(action: onChooseCodexAttachments) {
                Image(systemName: "paperclip")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(cardForeground.opacity(0.65))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("添加 Codex 附件")
            .help("添加附件，也可从 Finder 拖入或复制后粘贴")

            ZStack(alignment: .leading) {
                if codexDispatchModel.draft.isEmpty {
                    Text("给 Codex 发消息…")
                        .foregroundStyle(cardForeground.opacity(colorScheme == .dark ? 0.4 : 0.28))
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                CodexMessageTextField(
                    text: $codexDispatchModel.draft,
                    isFocused: $codexComposerFocused,
                    fontSize: fontSize,
                    textColor: NSColor(cardForeground),
                    attachFiles: codexDispatchModel.addAttachments,
                    submit: submitCodexDraft
                )
                .frame(height: fontSize + 7)
                .onDisappear { codexComposerFocused = false }
            }
            .font(.system(size: fontSize))
            .frame(maxWidth: .infinity, alignment: .leading)
            codexComposerAction
        }
    }

    private var codexAttachmentRow: some View {
        HStack(spacing: 6) {
            if !codexDispatchModel.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(codexDispatchModel.attachments, id: \.self) { file in
                            HStack(spacing: 4) {
                                Image(systemName: "doc")
                                Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Button {
                                    codexDispatchModel.attachments.removeAll { $0 == file }
                                    codexDispatchModel.attachmentNotice = nil
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                                        .frame(width: 18, height: NotchCardLayout.codexAttachmentRowHeight)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("移除附件 \(file.lastPathComponent)")
                            }
                            .frame(maxWidth: 200)
                            .padding(.leading, 6)
                            .padding(.trailing, 2)
                            .background(cardForeground.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            .help(file.path)
                        }
                    }
                }
            }
            if let notice = codexDispatchModel.attachmentNotice {
                if codexDispatchModel.attachments.isEmpty {
                    Text(notice).lineLimit(1).truncationMode(.middle).foregroundStyle(.orange).help(notice)
                } else {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                        .accessibilityLabel(notice).help(notice)
                }
            }
        }
        .font(.system(size: preferences.fontSize(for: .codex).points(11)))
        .frame(height: NotchCardLayout.codexAttachmentRowHeight)
    }

    private var canSendCodexDraft: Bool {
        codexDispatchModel.directory != nil && !codexDispatchModel.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var codexComposerAction: some View {
        Group {
            if codexDispatchModel.isSending {
                Button {
                    codexDispatchModel.isStopping = true
                    codexDispatchModel.replyStatus = "正在停止…"
                    codexDispatchModel.chatControl?.stop()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(cardForeground.opacity(codexDispatchModel.isStopping ? 0.3 : 0.7))
                        .frame(width: 24, height: 24)
                        .background(cardForeground.opacity(0.08), in: Circle())
                        .contentShape(Circle())
                }
                .disabled(codexDispatchModel.isStopping)
                .accessibilityLabel("停止 Codex 回复")
                .help(codexDispatchModel.isStopping ? "正在停止…" : "停止回复")
            } else {
                Button(action: submitCodexDraft) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(canSendCodexDraft ? Color.white : cardForeground.opacity(0.25))
                        .frame(width: 24, height: 24)
                        .background(canSendCodexDraft ? Color.accentColor : cardForeground.opacity(0.05), in: Circle())
                        .contentShape(Circle())
                }
                .disabled(!canSendCodexDraft)
                .accessibilityLabel("发送给 Codex")
                .help("发送消息（回车）")
            }
        }
        .buttonStyle(.plain)
    }

    private func newCodexConversation() {
        if visibleTranscript == .codex { onTranscriptVisibilityChanged(nil) }
        codexDispatchModel.resetConversation()
        codexComposerFocused = true
    }

    private func submitCodexDraft() {
        let message = codexDispatchModel.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, codexDispatchModel.directory != nil, !codexDispatchModel.isSending else { return }
        let attachments = codexDispatchModel.attachments
        codexDispatchModel.draft = ""
        codexDispatchModel.attachments = []
        codexDispatchModel.attachmentNotice = nil
        Task { @MainActor in
            if await !onSendCodex(message, attachments) {
                if codexDispatchModel.draft.isEmpty { codexDispatchModel.draft = message }
                let newerAttachments = codexDispatchModel.attachments
                codexDispatchModel.attachments = attachments + newerAttachments.filter { !attachments.contains($0) }
            }
        }
    }

    private var tickTickSection: some View {
        let tasks = visibleTickTickTasks
        return VStack(alignment: .leading, spacing: NotchCardLayout.taskSectionSpacing) {
            if showsTickTickContent {
                if cardLayout.taskViewportHeight > 0 {
                    taskList(tasks)
                }
                if let tickTickMessage, showsSecondaryTickTickMessage {
                    Text(tickTickMessage)
                        .font(.system(size: tickTickFontSize.points(10)))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .frame(height: NotchCardLayout.taskMessageHeight)
                        .help(tickTickMessage)
                }
            }
            if preferences.showsQuickAdd {
                composer
            }
        }
    }

    private var collectionStatus: some View {
        let state = collectionStatusModel.state
        let presentation = CollectionDropPresentation(state, queueProgress: collectionStatusModel.queueProgress)
        let fontSize = collectionStatusModel.fontApplication.map { preferences.fontSize(for: $0) } ?? .standard
        return HStack(spacing: 7) {
            if case .submitting = state {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: collectionStatusSymbol(for: state))
                    .foregroundStyle(collectionStatusColor(for: state))
            }
            Text(presentation.title)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            if !presentation.detail.isEmpty {
                Text(presentation.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: fontSize.points(12), weight: .medium))
        .frame(height: NotchCardLayout.collectionStatusContentHeight, alignment: .leading)
    }

    private func collectionStatusSymbol(for state: CollectionDropState) -> String {
        switch state {
        case .submitted, .savedToNotion, .savedToFeishu, .taskAdded:
            "checkmark.circle.fill"
        case .savedLinkOnly, .failed, .failedWithMessage, .unconfirmed, .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured:
            "exclamationmark.triangle.fill"
        case .taskInputUnavailable, .noActionableTask, .imageTextNotFound, .unreadableImage, .taskFailed:
            "exclamationmark.triangle.fill"
        case .readyTask, .recognizingTask:
            "sparkles"
        case .idle, .ready, .notConfigured, .invalidLink, .submitting:
            "link"
        }
    }

    private func collectionStatusColor(for state: CollectionDropState) -> Color {
        switch state {
        case .submitted, .savedToNotion, .savedToFeishu, .taskAdded:
            .green
        case .savedLinkOnly, .failed, .failedWithMessage, .unconfirmed, .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured:
            .orange
        case .taskInputUnavailable, .noActionableTask, .imageTextNotFound, .unreadableImage, .taskFailed:
            .orange
        case .idle, .ready, .readyTask, .recognizingTask, .notConfigured, .invalidLink, .submitting:
            .secondary
        }
    }

    private var chatModelComposer: some View {
        ChatModelComposer(
            model: chatModelDispatchModel,
            isFocused: $chatModelComposerFocused,
            onSend: onSendChatModel,
            onStop: onStopChatModel,
            title: "对话模型",
            fontSize: preferences.fontSize(for: .chatModel),
            inputPlaceholder: "给对话模型发消息…",
            unavailablePlaceholder: "配置模型后开始对话"
        )
    }

    private var dshComposer: some View {
        ChatModelComposer(
            model: dshConversation,
            isFocused: $dshComposerFocused,
            onSend: sendDSH,
            onStop: dshChatModel.stop,
            title: "DSH",
            fontSize: preferences.fontSize(for: .dsh),
            inputPlaceholder: "给 DSH 发消息…",
            unavailablePlaceholder: "配置 DSH CLI 后开始对话"
        )
        .accessibilityIdentifier("nexus-dsh-composer")
    }

    private func sendDSH(_ message: String) -> Bool {
        let sent = dshChatModel.send(message)
        if sent || dshConversation.errorMessage != nil { onTranscriptVisibilityChanged(.dsh) }
        return sent
    }

    private var workBuddyComposer: some View {
        ChatModelComposer(
            model: workBuddyConversation,
            isFocused: $workBuddyComposerFocused,
            onSend: sendWorkBuddy,
            onStop: workBuddyModel.stop,
            title: "WorkBuddy",
            fontSize: preferences.fontSize(for: .workBuddy),
            inputPlaceholder: "给 WorkBuddy 发消息…",
            unavailablePlaceholder: "WorkBuddy CLI 可用后开始对话"
        )
        .accessibilityIdentifier("nexus-workbuddy-composer")
    }

    private func sendWorkBuddy(_ message: String) -> Bool {
        let sent = workBuddyModel.send(message, defaultModel: preferences.workBuddyDefaultModel)
        if sent || workBuddyModel.replyStatus != nil { onTranscriptVisibilityChanged(.workBuddy) }
        return sent
    }

    private func resetWorkBuddyConversation() {
        workBuddyModel.reset()
        if visibleTranscript == .workBuddy { onTranscriptVisibilityChanged(nil) }
    }

    private func taskList(_ tasks: [TickTickTask]) -> some View {
        let rowHeight = NotchCardLayout.taskRowHeight(fontSize: tickTickFontSize)
        return ScrollView(.vertical, showsIndicators: tasks.count > 3) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(tasks) { task in
                    HStack(spacing: 8) {
                        Button { onComplete(task) } label: {
                            Image(systemName: "circle")
                                .foregroundStyle(cardForeground.opacity(0.86))
                        }
                        .buttonStyle(.plain)
                        .disabled(!tickTickModel.state.canWriteTasks)
                        Button {
                            onOpenTickTickTask(task)
                            onActionTriggered()
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(task.title)
                                    .font(.system(size: tickTickFontSize.points(14), weight: .semibold))
                                    .lineLimit(1)
                                Text(taskMetadata(task))
                                    .font(.system(size: tickTickFontSize.points(11), weight: .medium))
                                    .foregroundStyle(taskIsOverdue(task) ? .orange : .secondary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .help("在滴答清单中打开此任务")
                        .accessibilityLabel("打开任务：\(task.title)")
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: rowHeight, alignment: .leading)
                }
            }
        }
        .frame(height: cardLayout.taskViewportHeight)
    }

    private var composer: some View {
        HStack(spacing: 8) {
            composerSurface(focused: composerFocused) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(cardForeground.opacity(colorScheme == .dark ? 0.4 : 0.25))
                    .accessibilityHidden(true)
                    .onTapGesture { composerFocused = true }
                TextField(
                    "",
                    text: $draft,
                    prompt: Text("添加任务…")
                        .foregroundColor(cardForeground.opacity(colorScheme == .dark ? 0.4 : 0.28))
                )
                    .textFieldStyle(.plain)
                    .font(.system(size: tickTickFontSize.points(13)))
                    .focused($composerFocused)
                    .onSubmit(submitDraft)
                    .accessibilityLabel("添加任务")
            }
            .help("按回车添加任务")
            .disabled(!tickTickIsLoaded || quickAddProject == nil)

            quickAddProjectPicker
        }
        .onChange(of: tickTickSnapshot == nil) { snapshotMissing in
            if snapshotMissing { selectedQuickAddProjectID = nil }
        }
    }

    private var quickAddProjectPicker: some View {
        let projectName = quickAddProject?.name ?? "选择清单"
        return Menu {
            ForEach(writableQuickAddProjects) { project in
                Button {
                    selectedQuickAddProjectID = project.id
                } label: {
                    if project.id == quickAddProject?.id {
                        Label(project.name, systemImage: "checkmark")
                    } else {
                        Text(project.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(projectName)
                    .lineLimit(1)
                    .frame(maxWidth: 104)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: tickTickFontSize.points(12), weight: .medium))
            .padding(.horizontal, 9)
            .frame(height: NotchCardLayout.composerHeight)
            .background(
                cardForeground.opacity(colorScheme == .dark ? 0.08 : 0.045),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .help("选择新任务的清单")
        .accessibilityLabel("任务清单")
        .accessibilityValue(projectName)
        .disabled(!tickTickIsLoaded || writableQuickAddProjects.isEmpty)
    }

    private func composerSurface<Content: View>(focused: Bool, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8, content: content)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: NotchCardLayout.composerHeight)
        .background(
            cardForeground.opacity(colorScheme == .dark ? (focused ? 0.12 : 0.08) : (focused ? 0.065 : 0.035)),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(focused ? Color.accentColor.opacity(0.35) : .clear, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var tickTickIsLoaded: Bool {
        if case .loaded = tickTickModel.state { return true }
        return false
    }

    private var writableQuickAddProjects: [TickTickProject] {
        tickTickSnapshot?.projects.filter(\.isWritable) ?? []
    }

    private var quickAddProject: TickTickProject? {
        let projectID = selectedQuickAddProjectID ?? tickTickSnapshot?.defaultProjectID
        return writableQuickAddProjects.first { $0.id == projectID }
    }

    private func submitDraft() {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard tickTickIsLoaded, !tickTickModel.isAddingTask, !title.isEmpty,
              let projectID = quickAddProject?.id else { return }
        draft = ""
        onAdd(title, projectID)
    }

    private func reportCardHeight() {
        onCardHeightChanged(cardLayout.cardHeight)
    }

    private func taskMetadata(_ task: TickTickTask) -> String {
        let projectName = tickTickSnapshot?.projects.first(where: { $0.id == task.projectID })?.name ?? "未分类"
        guard let dateLabel = TickTickNotchPresentation.taskDateLabel(for: task) else { return projectName }
        return "\(projectName) · \(dateLabel)"
    }

    private func taskIsOverdue(_ task: TickTickTask) -> Bool {
        guard let date = task.scheduledDate else { return false }
        return date < Calendar.current.startOfDay(for: .now)
    }

    private var museStatus: WorkspaceStatus {
        switch museChatModel.state {
        case .connected: .ready
        case .opening, .reconnecting, .waitingToRetry: .busy
        case .authorizationRequired, .unavailable: .error
        case .disconnected: .unconfigured
        }
    }

    private var tickTickStatus: WorkspaceStatusDetail {
        switch tickTickModel.state {
        case let .loaded(_, warning):
            .init(state: warning == nil ? .ready : .warning, detail: warning ?? "任务已同步")
        case let .failed(_, message), let .incompatible(_, message):
            .init(state: .error, detail: message)
        case .reconnectRequired:
            .init(state: .error, detail: "需要重新连接")
        case .disconnected:
            .init(state: .unconfigured, detail: "尚未连接")
        case .loading:
            .init(state: .busy, detail: "正在刷新任务…")
        }
    }

    private var notionStatus: WorkspaceStatusDetail {
        if preferences.notesProvider == .feishu {
            let ready = notionConnectionModel.feishuNotesReady
            let detail = notionConnectionModel.feishuActionStatus ?? (ready ? "已配置" : "请配置飞书文档文件夹")
            return .init(state: ready ? .ready : .unconfigured, detail: detail)
        }
        let isReady = notionConnectionModel.status.isConnected
        let connection = isReady ? "已配置" : "尚未配置"
        let detail = [connection, notionConnectionModel.noteActionStatus].compactMap { $0 }.joined(separator: " · ")
        return .init(state: isReady ? .ready : .unconfigured, detail: detail)
    }

    private var calendarStatus: WorkspaceStatusDetail {
        if preferences.calendarProvider == .weComCLI {
            return cliCalendarStatus
        }
        if usesLocalCalendar {
            if localCalendarModel.isRequestingAccess { return .init(state: .busy, detail: "正在请求日历授权…") }
            guard localCalendarModel.canRead else {
                if let message = localCalendarModel.errorMessage { return .init(state: .error, detail: message) }
                return .init(state: .unconfigured, detail: "尚未授权读取")
            }
            guard !preferences.localCalendarSourceIDs.isEmpty else {
                return .init(state: .unconfigured, detail: "尚未选择日历")
            }
            if let message = localCalendarModel.calendarMessage { return .init(state: .error, detail: message) }
        } else {
            if weComCalendarModel.isConnecting || weComCalendarModel.isRefreshing {
                let detail = weComCalendarModel.hasLoadedFirstDay ? "今天已读取，正在补齐其他日程…" : "正在同步日程…"
                return .init(state: .busy, detail: detail)
            }
            guard preferences.weComCalendarSourceID != nil else {
                return .init(state: .unconfigured, detail: "尚未选择企业微信日历")
            }
            if let message = weComCalendarModel.calendarMessage {
                if weComCalendarModel.lastSyncedAt != nil {
                    return .init(state: .warning, detail: "\(message) · 显示上次同步结果")
                }
                if weComCalendarModel.hasLoadedFirstDay {
                    return .init(state: .warning, detail: "\(message) · 已显示今天的日程")
                }
                return .init(state: .error, detail: message)
            }
            if weComCalendarModel.lastSyncedAt != nil && weComCalendarModel.events.isEmpty {
                return .init(state: .ready, detail: "企微接口未返回后续日程")
            }
        }
        return .init(state: .ready, detail: "日程可用")
    }

    private var cliCalendarStatus: WorkspaceStatusDetail {
        guard weComCLICalendarModel.isConnected else {
            return .init(state: .unconfigured, detail: "尚未授权企微日历")
        }
        guard preferences.weComCLICalendarSourceID != nil else {
            return .init(state: .unconfigured, detail: "尚未选择企微 CLI 日历")
        }
        let savedTime = weComCLICalendarModel.lastSyncedAt.map {
            "上次同步 \($0.formatted(date: .omitted, time: .shortened))"
        }
        if let message = weComCLICalendarModel.message {
            return .init(state: savedTime == nil ? .error : .warning, detail: [message, savedTime].compactMap { $0 }.joined(separator: " · "))
        }
        if weComCLICalendarModel.isRefreshing {
            return .init(state: .busy, detail: "正在同步日程…")
        }
        return .init(state: .ready, detail: savedTime ?? "等待首次同步")
    }

    private var workBuddyStatus: WorkspaceStatus {
        switch workBuddyModel.state {
        case .available: .ready
        case .unavailable: .warning
        case .unchecked: .unconfigured
        case .checking: .busy
        }
    }
}
