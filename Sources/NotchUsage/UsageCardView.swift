import Combine
import SwiftUI
import UniformTypeIdentifiers
import NotchUsageCore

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
    @Published var replyFailed = false
    var chatControl: CodexChatControl?
    @Published var turns: [ChatModelTurn] = []
    @Published var threadID: String?
    var threadModel: String?
    @Published var draft = ""
    @Published var attachmentDraft = WorkspaceAttachmentDraft()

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
        replyFailed = false
    }
}

@MainActor
final class CollectionStatusModel: ObservableObject {
    struct Row: Identifiable, Equatable {
        enum Kind: Hashable {
            case task, queue, web, transcription
        }

        let id: Kind
        let state: CollectionDropState
        var queueProgress: CollectionQueueProgress?
        var fontApplication: WorkspaceFontApplication?
    }

    struct PendingPreview: Identifiable, Equatable {
        let id: UUID
        let title: String
    }

    @Published var rows: [Row] = []
    @Published var pendingPreviews: [PendingPreview] = []

    var rowCount: Int {
        max(rows.count, pendingPreviews.isEmpty ? 0 : 1)
    }
}

@MainActor
final class NotionConnectionCardModel: ObservableObject {
    @Published var obsidianStatus = WorkspaceStatusDetail(state: .unconfigured, detail: "请先连接 Obsidian 仓库")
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
    @ObservedObject var museChatModel: MuseChatModel
    @ObservedObject var dshChatModel: DSHChatModel
    @ObservedObject var dshConversation: ChatModelDispatchModel
    @ObservedObject var naviModel: ChatModelDispatchModel
    @ObservedObject var naviConversation: NaviConversation
    @ObservedObject var antigravityModel: ChatModelDispatchModel
    @ObservedObject var antigravityConversation: AntigravityConversation
    @ObservedObject var collectionStatusModel: CollectionStatusModel
    @ObservedObject var notionConnectionModel: NotionConnectionCardModel
    @ObservedObject var quickCaptureModel: QuickCaptureModel
    @ObservedObject var localCalendarModel: LocalCalendarModel
    @ObservedObject var weComCalendarModel: WeComCalendarModel
    @ObservedObject var weComCLICalendarModel: WeComCLICalendarModel
    @Environment(\.colorScheme) private var colorScheme
    var preferences: PopupWorkspacePreferences
    let onOpenConfiguration: () -> Void
    let onOpenQuickCapture: () -> Void
    let onCloseQuickCapture: () -> Void
    let onActivateQuickCapture: () -> Bool
    let onOpenCalendarSettings: () -> Void
    let onOpenCalendarEvent: (WorkspaceCalendarEvent, WorkspaceCalendarProvider) -> Void
    let onComplete: (TickTickTask) -> Void
    let onOpenTickTickTask: (TickTickTask) -> Void
    let onRefreshTasksAndCalendar: () -> Void
    let onAdd: (String, String) -> Void
    let onCreateNotionMeetingRecord: () -> Void
    let onCreateNotionNote: () -> Void
    let onPasteClipboard: () -> Void
    let onOpenCollectionPreview: (UUID) -> Void
    let onSendCodex: (String, [URL]) async -> Bool
    let onChooseChatAttachments: (WorkspaceTranscriptSource) -> Void
    let onOpenMuseSettings: () -> Void
    let onOpenNaviSettings: () -> Void
    let onOpenAntigravitySettings: () -> Void
    let onOpenPermissionSettings: () -> Void
    let onActionTriggered: () -> Void
    let onComposerFocusChanged: (Bool) -> Void
    let onActivateChatComposer: () -> Bool
    let onCardHeightChanged: (CGFloat) -> Void
    let onTranscriptVisibilityChanged: (WorkspaceTranscriptSource?) -> Void

    @State private var draft = ""
    @State private var selectedQuickAddProjectID: String?
    @State private var chatComposerFocusRequest: WorkspaceTranscriptSource?
    @State private var calendarNow = Date.now
    @FocusState private var composerFocused: Bool
    @State private var codexComposerFocused = false
    @FocusState private var workBuddyComposerFocused: Bool
    @FocusState private var museComposerFocused: Bool
    @State private var dshComposerFocused = false
    @State private var naviComposerFocused = false
    @FocusState private var antigravityComposerFocused: Bool

    init(
        model: UsageCardModel,
        tickTickModel: TickTickCardModel = TickTickCardModel(),
        workBuddyModel: WorkBuddyCardModel = WorkBuddyCardModel(),
        codexDispatchModel: CodexDispatchModel = CodexDispatchModel(),
        transcriptModel: ConversationTranscriptModel = ConversationTranscriptModel(),
        museChatModel: MuseChatModel = MuseChatModel(),
        dshChatModel: DSHChatModel = DSHChatModel(),
        naviConversation: NaviConversation = NaviConversation(),
        antigravityConversation: AntigravityConversation = AntigravityConversation(),
        collectionStatusModel: CollectionStatusModel = CollectionStatusModel(),
        notionConnectionModel: NotionConnectionCardModel = NotionConnectionCardModel(),
        quickCaptureModel: QuickCaptureModel,
        localCalendarModel: LocalCalendarModel = LocalCalendarModel(),
        weComCalendarModel: WeComCalendarModel = WeComCalendarModel(),
        weComCLICalendarModel: WeComCLICalendarModel = WeComCLICalendarModel(),
        preferences: PopupWorkspacePreferences = .default,
        onOpenConfiguration: @escaping () -> Void = {},
        onOpenQuickCapture: @escaping () -> Void = {},
        onCloseQuickCapture: @escaping () -> Void = {},
        onActivateQuickCapture: @escaping () -> Bool = { true },
        onOpenCalendarSettings: @escaping () -> Void = {},
        onOpenCalendarEvent: @escaping (WorkspaceCalendarEvent, WorkspaceCalendarProvider) -> Void = { _, _ in },
        onComplete: @escaping (TickTickTask) -> Void = { _ in },
        onOpenTickTickTask: @escaping (TickTickTask) -> Void = { _ in },
        onRefreshTasksAndCalendar: @escaping () -> Void = {},
        onAdd: @escaping (String, String) -> Void = { _, _ in },
        onCreateNotionMeetingRecord: @escaping () -> Void = {},
        onCreateNotionNote: @escaping () -> Void = {},
        onPasteClipboard: @escaping () -> Void = {},
        onOpenCollectionPreview: @escaping (UUID) -> Void = { _ in },
        onSendCodex: @escaping (String, [URL]) async -> Bool = { _, _ in false },
        onChooseChatAttachments: @escaping (WorkspaceTranscriptSource) -> Void = { _ in },
        onOpenMuseSettings: @escaping () -> Void = {},
        onOpenNaviSettings: @escaping () -> Void = {},
        onOpenAntigravitySettings: @escaping () -> Void = {},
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
        self.museChatModel = museChatModel
        self.dshChatModel = dshChatModel
        self.dshConversation = dshChatModel.conversation
        self.naviConversation = naviConversation
        self.naviModel = naviConversation.model
        self.antigravityConversation = antigravityConversation
        self.antigravityModel = antigravityConversation.model
        self.collectionStatusModel = collectionStatusModel
        self.notionConnectionModel = notionConnectionModel
        self.quickCaptureModel = quickCaptureModel
        self.localCalendarModel = localCalendarModel
        self.weComCalendarModel = weComCalendarModel
        self.weComCLICalendarModel = weComCLICalendarModel
        self.preferences = preferences.normalized
        self.onOpenConfiguration = onOpenConfiguration
        self.onOpenQuickCapture = onOpenQuickCapture
        self.onCloseQuickCapture = onCloseQuickCapture
        self.onActivateQuickCapture = onActivateQuickCapture
        self.onOpenCalendarSettings = onOpenCalendarSettings
        self.onOpenCalendarEvent = onOpenCalendarEvent
        self.onComplete = onComplete
        self.onOpenTickTickTask = onOpenTickTickTask
        self.onRefreshTasksAndCalendar = onRefreshTasksAndCalendar
        self.onAdd = onAdd
        self.onCreateNotionMeetingRecord = onCreateNotionMeetingRecord
        self.onCreateNotionNote = onCreateNotionNote
        self.onPasteClipboard = onPasteClipboard
        self.onOpenCollectionPreview = onOpenCollectionPreview
        self.onSendCodex = onSendCodex
        self.onChooseChatAttachments = onChooseChatAttachments
        self.onOpenMuseSettings = onOpenMuseSettings
        self.onOpenNaviSettings = onOpenNaviSettings
        self.onOpenAntigravitySettings = onOpenAntigravitySettings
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

    private var tickTickFontSize: WorkspaceFontSize { preferences.fontSize(for: .tickTick) }
    private var notionFontSize: WorkspaceFontSize { preferences.fontSize(for: .notion) }
    private var calendarFontSize: WorkspaceFontSize { preferences.fontSize(for: .calendar) }

    private var calendarEventsByProvider: [WorkspaceCalendarProvider: [WorkspaceCalendarEvent]] {
        [
            .local: localCalendarModel.events,
            .weCom: weComCalendarModel.events,
            .weComCLI: weComCLICalendarModel.events
        ]
    }

    private var calendarAgenda: WorkspaceCalendarAgenda {
        WorkspaceCalendarAgenda(eventsByProvider: calendarEventsByProvider,
                                activeProviders: preferences.activeCalendarProviders, now: calendarNow)
    }

    private var weComCalendarEmptyMessage: String {
        weComCalendarModel.events.isEmpty ? "企微接口未返回后续日程" : "暂无可显示的后续日程"
    }

    private var cardLayout: NotchCardLayout {
        NotchCardLayout.resolve(
            preferences: preferences,
            taskCount: visibleTickTickTasks.count,
            hasTickTickMessage: showsSecondaryTickTickMessage,
            showsTickTickContent: showsTickTickContent,
            collectionStatusRowCount: collectionStatusModel.rowCount,
            calendarEventCount: calendarAgenda.count,
            showsChatAttachmentRow: selectedConversation.flatMap { chatAttachmentBinding($0) }?.wrappedValue.isVisible == true,
            quickCaptureExpanded: quickCaptureModel.isExpanded,
            quickCaptureHasWarning: quickCaptureModel.warning != nil
        )
    }

    private var cardForeground: Color {
        colorScheme == .dark ? .white : .primary
    }

    private var paletteColors: WorkspacePaletteColors? {
        preferences.palette.colors(for: colorScheme)
    }

    private var workspaceAccent: Color {
        paletteColors?.accent ?? .accentColor
    }

    private var cardBackground: Color {
        paletteColors?.surface ?? (colorScheme == .dark ? .black.opacity(0.9) : .white.opacity(0.96))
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
                ScrollViewReader { proxy in
                    ScrollView(axes) {
                        workspaceContent(transcriptSource: source)
                            .frame(width: contentWidth, height: contentHeight, alignment: .top)
                    }
                    .onAppear {
                        if quickCaptureModel.isExpanded { proxy.scrollTo(WorkspaceCardSection.quickCapture, anchor: .bottom) }
                    }
                    .onChange(of: quickCaptureModel.isExpanded) { expanded in
                        if expanded { proxy.scrollTo(WorkspaceCardSection.quickCapture, anchor: .bottom) }
                    }
                }
            }
        }
        .workspacePalette(paletteColors)
        .onAppear(perform: reportCardHeight)
        .onChange(of: cardLayout.cardHeight, perform: onCardHeightChanged)
        .onChange(of: codexDispatchModel.isSending) { noteReplyCompletion($0, from: .codex) }
        .onChange(of: workBuddyConversation.isSending) { noteReplyCompletion($0, from: .workBuddy) }
        .onChange(of: dshConversation.isSending) { noteReplyCompletion($0, from: .dsh) }
        .onChange(of: museChatModel.isResponding) { noteReplyCompletion($0, from: .muse) }
        .onChange(of: naviModel.isSending) { noteReplyCompletion($0, from: .navi) }
        .onChange(of: antigravityModel.isSending) { noteReplyCompletion($0, from: .antigravity) }
        .onChange(of: calendarEventsByProvider) { _ in calendarNow = .now }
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
        let layout = cardLayout
        let sections = layout.contentSections
        return VStack(alignment: .leading, spacing: NotchCardLayout.cardSectionSpacing) {
            if let first = layout.headerSection {
                workspaceHeader(first)
            }
            ForEach(sections, id: \.self) { section in
                if section != sections.first {
                    Divider().overlay(cardForeground.opacity(0.18))
                }
                switch section {
                case .aiChat: aiChatSection
                case .tickTick: tickTickSection
                case .calendar: calendarSection(showsAddButton: layout.showsCalendarAddInList)
                case .quickCapture: quickCaptureSection
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(cardForeground)
        .padding(NotchCardLayout.contentPadding)
        .padding(.top, model.topInset)
        .frame(width: NotchCardLayout.cardWidth, height: layout.cardHeight + model.topInset, alignment: .topLeading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.28) : Color.black.opacity(0.2), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onChange(of: hasFocusedComposer) { onComposerFocusChanged($0) }
    }

    private var hasFocusedComposer: Bool {
        composerFocused || codexComposerFocused || workBuddyComposerFocused || museComposerFocused
            || naviComposerFocused || dshComposerFocused || antigravityComposerFocused
    }

    private func workspaceHeader(_ section: WorkspaceCardSection) -> some View {
        let fontSize: WorkspaceFontSize = switch section {
        case .aiChat, .quickCapture: .standard
        case .tickTick: tickTickFontSize
        case .calendar: calendarFontSize
        }
        let title = switch section {
        case .quickCapture: "工作台"
        default: section.title
        }
        let reservesCalendarSyncTime = preferences.activeCalendarProviders.contains(.weComCLI)
        return HStack {
            HStack(spacing: NotchCardLayout.headerTitleSpacing) {
                Text(title)
                    .font(fontSize == .standard ? .headline : .system(size: fontSize.points(13), weight: .semibold))
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityAddTraits(.isHeader)
                if section == .calendar {
                    calendarAddButton(inHeader: true)
                }
                if section == .tickTick, showsTickTickContent, tickTickSnapshot != nil {
                    Text("\(visibleTickTickTasks.count) 项")
                        .font(.system(size: fontSize.points(11)))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                if section == .calendar, reservesCalendarSyncTime,
                   let updated = weComCLICalendarModel.lastSyncedAt {
                    calendarSyncTime(updated)
                }
            }
            .frame(
                width: NotchCardLayout.titleWidth(for: section, reservesCalendarSyncTime: reservesCalendarSyncTime),
                alignment: .leading
            )
            Spacer(minLength: 0)
            HStack(spacing: NotchCardLayout.headerActionSpacing) {
                if preferences.showsWorkspaceRefreshButton {
                    let refreshLabel = switch (preferences.calendarEnabled, preferences.tickTickTasksEnabled) {
                    case (true, true): "刷新日历和滴答清单任务"
                    case (true, false): "刷新日历"
                    default: "刷新滴答清单任务"
                    }
                    Button(action: onRefreshTasksAndCalendar) {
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

    private func calendarSyncTime(_ updated: Date) -> some View {
        let time = updated.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        let compactTime = String(format: "%02d:%02d", calendar.component(.hour, from: updated),
                                 calendar.component(.minute, from: updated))
        return ViewThatFits(in: .horizontal) {
            Text("同步 \(time)").fixedSize(horizontal: true, vertical: false)
            Text(time).fixedSize(horizontal: true, vertical: false)
            Text(compactTime).minimumScaleFactor(0.75)
        }
        .font(.system(size: calendarFontSize.points(9)))
        .foregroundStyle(weComCLICalendarModel.message == nil ? Color.secondary : Color.orange)
        .lineLimit(1)
        .accessibilityLabel("上次同步 \(time)")
        .help(cliCalendarStatus.detail)
    }

    private var workspaceStatusIndicator: some View {
        let statuses = preferences.workspaceCardSections.flatMap { section -> [(name: String, status: WorkspaceStatusDetail)] in
            switch section {
            case .aiChat:
                var sources = preferences.visibleConversationSources
                if preferences.showsCodexSummary { sources.append(.codex) }
                return sources.map { source in
                    let status = chatStatus(source)
                    return (source.settingsSection.rawValue, .init(state: status.connection, detail: status.connectionDetail))
                }
            case .tickTick:
                return [(section.title, tickTickStatus)]
            case .calendar:
                let sources = calendarStatuses.map { ($0.provider.settingsTitle, $0.status) }
                return sources.isEmpty ? [(section.title, .init(state: .unconfigured, detail: "尚未选择来源"))] : sources
            case .quickCapture:
                return preferences.showsWorkspaceNoteActions ? [(preferences.notesProvider.title, notionStatus)] : []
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

    private func calendarSection(showsAddButton: Bool) -> some View {
        let agenda = calendarAgenda
        let rowHeight = NotchCardLayout.calendarRowHeight(fontSize: calendarFontSize)
        return HStack(alignment: .top, spacing: 6) {
            if !agenda.isEmpty {
                WorkspaceCalendarTimeline(agenda: agenda, now: calendarNow, fontSize: calendarFontSize,
                                          showsProvider: preferences.activeCalendarProviders.count > 1) { event in
                    guard let provider = event.sourceProvider else { return }
                    onActionTriggered()
                    onOpenCalendarEvent(event, provider)
                }
            } else {
                calendarEmptyRow.frame(height: rowHeight)
            }
            if showsAddButton {
                calendarAddButton(inHeader: false, showsTitle: agenda.isEmpty)
                    .frame(height: rowHeight)
            }
        }
    }

    private func calendarAddButton(inHeader: Bool, showsTitle: Bool = false) -> some View {
        Button {
            onActionTriggered()
            CalendarEventCreationWindow.shared.show(
                model: localCalendarModel, weCom: weComCalendarModel,
                appearance: preferences.appearance, palette: preferences.palette,
                openCalendarSettings: onOpenCalendarSettings, openPermissions: onOpenPermissionSettings
            )
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "calendar.badge.plus")
                    .font(.system(size: calendarFontSize.points(inHeader ? 12 : 14), weight: .medium))
                if showsTitle {
                    Text("添加日程").font(.system(size: calendarFontSize.points(11), weight: .medium))
                }
            }
            .padding(.horizontal, inHeader ? 0 : 6)
            .frame(width: inHeader ? NotchCardLayout.headerActionWidth : nil,
                   height: inHeader ? NotchCardLayout.headerHeight : 26)
            .foregroundStyle(workspaceAccent)
            .background(workspaceAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: inHeader ? 5 : 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("添加日程")
        .accessibilityLabel("添加日程")
    }

    @ViewBuilder
    private var calendarEmptyRow: some View {
        let statuses = calendarStatuses
        if statuses.allSatisfy({ $0.status.state == .unconfigured }) {
            let title = statuses.count == 1 ? statuses[0].status.detail : "选择日历来源"
            Button(title, action: onOpenCalendarSettings)
                .buttonStyle(.link)
                .font(.system(size: calendarFontSize.points(11)))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(calendarEmptyMessage(statuses)).font(.system(size: calendarFontSize.points(11))).foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func calendarEmptyMessage(_ statuses: [(provider: WorkspaceCalendarProvider, status: WorkspaceStatusDetail)]) -> String {
        if let issue = statuses.first(where: { [.busy, .error, .warning].contains($0.status.state) }) {
            return statuses.count == 1 ? issue.status.detail : "\(issue.provider.settingsTitle) · \(issue.status.detail)"
        }
        if let missing = statuses.first(where: { $0.status.state == .unconfigured }) {
            return "\(missing.provider.settingsTitle) · \(missing.status.detail)"
        }
        if statuses.contains(where: { $0.provider == .weCom }) {
            guard let synced = weComCalendarModel.lastSyncedAt else { return "企微 CalDAV · 等待首次同步" }
            let time = synced.formatted(date: .omitted, time: .shortened)
            return "企微 CalDAV · \(time) · \(weComCalendarEmptyMessage)"
        }
        return "所选日历未来 7 天暂无日程"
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
                case .workBuddy: workBuddyComposer
                case .muse: museInput
                case .dsh: dshComposer
                case .navi: naviInput
                case .antigravity: antigravityInput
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

    private func chatStatus(_ source: WorkspaceTranscriptSource) -> WorkspaceAIChatStatus {
        let connection: WorkspaceStatus
        let connectionDetail: String
        let replyDetail: String?
        let hasError: Bool
        switch source {
        case .codex:
            let presentation = codexDispatchModel.composerPresentation
            let status = codexStatus
            connection = status.state
            connectionDetail = status.detail
            replyDetail = presentation.toolbarStatusText ?? presentation.transcriptStatusText
            hasError = codexDispatchModel.replyFailed || presentation.toolbarStatusText != nil
        case .workBuddy:
            connection = workBuddyStatus
            connectionDetail = workBuddyModel.state.cardText
            replyDetail = workBuddyModel.replyStatus
            hasError = workBuddyConversation.errorMessage != nil
        case .dsh:
            connection = dshChatModel.connectionState
            connectionDetail = dshChatModel.connectionDetail
            replyDetail = dshConversation.errorMessage ?? dshChatModel.desktopHandoffStatus ?? dshChatModel.replyStatus
            hasError = dshConversation.errorMessage != nil
        case .muse:
            let connected = museChatModel.state == .connected
            connection = museStatus
            connectionDetail = connected ? museChatModel.state.title : museChatModel.status
            replyDetail = connected && (museChatModel.isResponding || museChatModel.hasReplyIssue) ? museChatModel.status : nil
            hasError = museChatModel.hasReplyIssue
        case .navi:
            connection = naviConversation.availability == .ready ? .ready : .warning
            connectionDetail = naviConversation.availability.message ?? "可使用本机 Navi 对话"
            replyDetail = naviModel.errorMessage ?? naviModel.activityMessage
            hasError = naviModel.errorMessage != nil
        case .antigravity:
            let summary = antigravityConversation.connection.summary
            connection = switch summary.indicator {
            case .connected: .ready
            case .checking: .busy
            case .warning: .warning
            case .idle, .available: .unconfigured
            }
            connectionDetail = summary.detail
            replyDetail = antigravityConversation.notice
            hasError = antigravityModel.errorMessage != nil
        }
        return .init(
            connection: connection, connectionDetail: connectionDetail,
            isResponding: isResponding(source), isUnread: transcriptModel.unreadSources.contains(source),
            hasError: hasError, replyDetail: replyDetail
        )
    }

    private func isResponding(_ source: WorkspaceTranscriptSource) -> Bool {
        switch source {
        case .codex: codexDispatchModel.isSending
        case .workBuddy: workBuddyConversation.isSending
        case .muse: museChatModel.isResponding
        case .dsh: dshConversation.isSending
        case .navi: naviModel.isSending
        case .antigravity: antigravityModel.isSending
        }
    }

    private func hasMessages(_ source: WorkspaceTranscriptSource) -> Bool {
        switch source {
        case .codex: !codexDispatchModel.turns.isEmpty
        case .workBuddy: !workBuddyConversation.turns.isEmpty
        case .muse: !museChatModel.transcript.messages.isEmpty
        case .dsh: !dshConversation.turns.isEmpty
        case .navi: !naviModel.turns.isEmpty
        case .antigravity: !antigravityModel.turns.isEmpty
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
        workBuddyComposerFocused = false
        museComposerFocused = false
        dshComposerFocused = false
        naviComposerFocused = false
        antigravityComposerFocused = false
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
        if source == .dsh && dshConversation.modelName == nil { return }
        guard onActivateChatComposer() else { return }

        switch source {
        case .codex: codexComposerFocused = true
        case .workBuddy: workBuddyComposerFocused = true
        case .muse: museComposerFocused = true
        case .dsh: dshComposerFocused = true
        case .navi: naviComposerFocused = true
        case .antigravity: antigravityComposerFocused = true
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
            HStack(spacing: 12) {
                chatToolbarButton(
                    "新对话", symbol: "square.and.pencil",
                    help: source == .muse ? "Muse 使用同一个主聊天" : "开始新对话"
                ) { startNewChat(source) }
                .disabled(source == .muse || isResponding(source) || (source == .dsh && dshChatModel.isOpeningDesktop)
                          || (source == .antigravity && !antigravityConversation.canCreateConversation))

                chatContinueButton(source)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                chatToolbarMoreActions(source)
                chatRecordButton(source)
            }
        }
        .frame(height: NotchCardLayout.aiChatToolbarHeight)
    }

    private func chatToolbarButton(
        _ title: String, symbol: String, help: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).frame(width: 13)
                Text(title).lineLimit(1)
            }
            .font(.system(size: 11))
            .fixedSize(horizontal: true, vertical: false)
            .frame(height: NotchCardLayout.aiChatToolbarHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(help)
    }

    private func startNewChat(_ source: WorkspaceTranscriptSource) {
        switch source {
        case .codex: newCodexConversation()
        case .workBuddy: resetWorkBuddyConversation()
        case .muse: return
        case .dsh: dshChatModel.reset()
        case .navi: naviConversation.newConversation()
        case .antigravity:
            antigravityConversation.newConversation()
            onTranscriptVisibilityChanged(.antigravity)
            return
        }
        if visibleTranscript == source { onTranscriptVisibilityChanged(nil) }
        chatComposerFocusRequest = source
    }

    private func chatRecordButton(_ source: WorkspaceTranscriptSource) -> some View {
        let isExpanded = visibleTranscript == source
        let title = isExpanded ? "收起对话记录" : "展开对话记录"
        return Button {
            toggleTranscript(source)
        } label: {
            Image(systemName: isExpanded ? "text.bubble.fill" : "text.bubble")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isExpanded ? workspaceAccent : cardForeground.opacity(0.75))
                .frame(width: 24, height: NotchCardLayout.aiChatToolbarHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }

    private var openCodexButton: some View {
        chatToolbarButton(
            "在 Codex 继续", symbol: "arrow.up.right.square",
            help: codexDesktopURL == nil ? "打开 Codex 桌面端" : "在 Codex 桌面端打开当前对话",
            action: openCodexConversation
        )
    }

    @ViewBuilder
    private func chatContinueButton(_ source: WorkspaceTranscriptSource) -> some View {
        switch source {
        case .codex:
            openCodexButton
        case .dsh:
            chatToolbarButton(
                "在 DSH 继续", symbol: "arrow.up.right.square",
                help: dshChatModel.desktopHandoffStatus ?? (dshChatModel.sessionID == nil
                    ? "先完成一轮 DSH 对话" : "在 DeepSeek Harness 桌面端打开当前会话")
            ) {
                Task { @MainActor in
                    if await dshChatModel.continueInDesktop() { onActionTriggered() }
                }
            }
            .disabled(dshChatModel.sessionID == nil || dshConversation.isSending || dshChatModel.isOpeningDesktop)
        case .navi:
            chatToolbarButton(
                "在 Navi 继续", symbol: "arrow.up.right.square",
                help: "打开 Navi 桌面端的当前会话", action: openNaviDesktop
            )
            .disabled(naviModel.isSending)
        case .antigravity:
            if antigravityConversation.canContinueInDesktop {
                chatToolbarButton("在 Antigravity 继续", symbol: "arrow.up.right.square",
                                  help: "打开 Antigravity 中已确认的当前会话") {
                    onTranscriptVisibilityChanged(.antigravity)
                    antigravityConversation.continueInDesktop(onOpened: onActionTriggered)
                }
            }
        case .muse:
            chatToolbarButton(
                "在 Muse 继续", symbol: "arrow.up.right.square",
                help: "打开 Muse 主聊天", action: openMuseConversation
            )
        case .workBuddy:
            EmptyView()
        }
    }

    @ViewBuilder
    private func chatToolbarMoreActions(_ source: WorkspaceTranscriptSource) -> some View {
        let workBuddyRetry = source == .workBuddy && !workBuddyConversation.isSending
            ? workBuddyConversation.turns.last.flatMap { $0.completed ? nil : $0.prompt } : nil
        let dshRetry = source == .dsh && !dshConversation.isSending && dshConversation.turns.last?.completed == false

        let naviNeedsPermission = source == .navi && naviConversation.availability == .authorizationRequired

        if naviNeedsPermission || workBuddyRetry != nil || dshRetry || source == .antigravity {
            Menu {
                if let workBuddyRetry { Button("重试") { _ = sendWorkBuddy(workBuddyRetry) } }
                if dshRetry { Button("重试") { if dshChatModel.retry() { onTranscriptVisibilityChanged(.dsh) } } }
                if naviNeedsPermission { Button("应用权限", action: onOpenPermissionSettings) }
                if source == .antigravity {
                    Button("Antigravity 设置", action: onOpenAntigravitySettings)
                    if antigravityConversation.canCopyResumeCommand {
                        Button("复制原会话命令", action: antigravityConversation.copyResumeCommand)
                    }
                    if antigravityConversation.canCopyCLIDiagnostic {
                        Button("复制 CLI 诊断", action: antigravityConversation.copyCLIDiagnostic)
                    }
                    if antigravityConversation.needsReview {
                        Divider()
                        if antigravityConversation.reviewSessionID != nil {
                            Button("已核对送达，继续原会话") { antigravityConversation.confirmDelivery(received: true) }
                            if antigravityConversation.canMarkUndelivered {
                                Button("已核对未送达，保留草稿") { antigravityConversation.confirmDelivery(received: false) }
                            }
                        } else {
                            Button("已核对，结束本轮") { antigravityConversation.acknowledgeUnknownSession() }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 18, height: NotchCardLayout.aiChatToolbarHeight)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("更多对话操作")
        }
    }

    private var codexSummary: some View {
        HStack(spacing: 8) {
            WorkspaceApplicationIconView(icon: .application(.codex), size: 16)
            Text("Codex").font(.system(size: preferences.fontSize(for: .codex).points(13), weight: .semibold))
            chatStatus(.codex).indicator
            Spacer()
            openCodexButton
            chatRecordButton(.codex)
        }
        .buttonStyle(.plain)
        .font(.system(size: preferences.fontSize(for: .codex).points(11)))
        .frame(height: NotchCardLayout.compactCodexSummaryHeight)
    }

    private var quickCaptureSection: some View {
        VStack(alignment: .leading, spacing: NotchCardLayout.cardSectionSpacing) {
            HStack(spacing: 4) {
                quickCaptureButton
                if preferences.showsWorkspaceNoteActions {
                    Rectangle()
                        .fill(cardForeground.opacity(0.12))
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 3)
                        .accessibilityHidden(true)
                    workspaceNoteButton(
                        "笔记", symbol: "note.text",
                        shortcut: preferences.notionNoteShortcut, action: onCreateNotionNote
                    )
                    workspaceNoteButton(
                        "会议纪要", symbol: "person.2",
                        shortcut: preferences.notionMeetingNotesShortcut, action: onCreateNotionMeetingRecord
                    )
                }
                Spacer(minLength: 0)
                Button(action: onPasteClipboard) {
                    Label("粘贴", systemImage: "doc.on.clipboard")
                        .font(.system(size: 12))
                        .padding(.horizontal, 6)
                        .frame(height: NotchCardLayout.quickCaptureRowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workspace-paste")
                .help("粘贴抖音分享、网页链接、文本或图片")
            }
            .frame(height: NotchCardLayout.quickCaptureRowHeight)

            if quickCaptureModel.isExpanded {
                QuickCaptureComposer(
                    model: quickCaptureModel,
                    saveShortcut: preferences.quickCaptureSaveShortcut,
                    activateEditor: onActivateQuickCapture,
                    onClose: onCloseQuickCapture
                )
            }
            if collectionStatusModel.rowCount > 0 {
                VStack(spacing: NotchCardLayout.cardSectionSpacing) {
                    ForEach(collectionStatusModel.rows) { row in
                        collectionStatus(row, showsPending: row.id == collectionStatusModel.rows.last?.id)
                    }
                    if collectionStatusModel.rows.isEmpty {
                        collectionStatus(nil, showsPending: true)
                    }
                }
            }
        }
        .id(WorkspaceCardSection.quickCapture)
    }

    private var quickCaptureButton: some View {
        Button(action: quickCaptureModel.isExpanded ? onCloseQuickCapture : onOpenQuickCapture) {
            HStack(spacing: 5) {
                Label("速记", systemImage: "square.and.pencil")
                    .font(.system(size: 12, weight: .medium))
                Image(systemName: quickCaptureModel.isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: NotchCardLayout.quickCaptureRowHeight)
            .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover(perform: quickCaptureModel.rowHovered)
        .help(quickCaptureModel.isExpanded ? "收起速记" : "打开速记")
        .accessibilityLabel("速记")
        .accessibilityValue(quickCaptureModel.isExpanded ? "已展开" : "已收起")
        .accessibilityIdentifier("workspace-quick-capture")
    }

    private func workspaceNoteButton(
        _ title: String, symbol: String, shortcut: NotionMeetingNotesShortcut, action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            onActionTriggered()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(title)
                    .lineLimit(1)
            }
            .font(.system(size: notionFontSize.points(12), weight: .medium))
        }
        .buttonStyle(WorkspaceNoteButtonStyle())
        .help("在\(preferences.notesProvider.title)中新建\(title)（\(shortcut.compactDisplayName)）")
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
        fileComposer(
            .navi, model: naviModel, focused: $naviComposerFocused, enabled: true,
            canSubmit: naviConversation.availability == .ready && !naviConversation.isRefreshingReply,
            placeholder: "给 Navi 发消息…",
            send: { prompt, attachments in
                onTranscriptVisibilityChanged(.navi)
                return naviConversation.send(prompt, attachments: attachments)
            },
            stop: naviConversation.stop
        )
        .onAppear(perform: naviConversation.refreshAvailability)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            naviConversation.refreshAvailability()
        }
    }

    private var naviNotice: String? {
        naviModel.errorMessage ?? naviConversation.availability.message ?? naviModel.activityMessage
    }

    private var antigravityInput: some View {
        ChatModelComposer(
            model: antigravityModel,
            isFocused: $antigravityComposerFocused,
            onSend: { prompt in
                guard antigravityConversation.send(prompt) else { return false }
                onTranscriptVisibilityChanged(.antigravity)
                return true
            },
            onStop: antigravityConversation.stop,
            title: "Antigravity",
            fontSize: preferences.fontSize(for: .antigravity),
            inputPlaceholder: "给 Antigravity 发消息…",
            unavailablePlaceholder: "检查本机 Antigravity CLI",
            allowsSending: antigravityConversation.canSend
        )
        .accessibilityIdentifier("nexus-antigravity-composer")
    }

    @ViewBuilder
    private func transcriptCard(_ source: WorkspaceTranscriptSource) -> some View {
        let fontSize = preferences.fontSize(for: source.fontApplication)
        if source == .muse {
            MuseChatView(
                model: museChatModel,
                selectsText: $transcriptModel.selectsText,
                foreground: cardForeground,
                background: paletteColors?.surface ?? (colorScheme == .dark ? .black : .white),
                status: chatStatus(.muse),
                fontSize: fontSize,
                onClose: { onTranscriptVisibilityChanged(nil) },
                onFocusTranscript: { museComposerFocused = false }
            )
            .id(source)
        } else {
            let refreshReply: (() -> Void)? = switch source {
            case .navi: naviConversation.refreshReply
            case .antigravity: antigravityConversation.refreshReply
            default: nil
            }
            let turns: [ChatModelTurn] = switch source {
            case .codex: codexDispatchModel.turns
            case .workBuddy: workBuddyConversation.turns
            case .muse: []
            case .dsh: dshConversation.turns
            case .navi: naviModel.turns
            case .antigravity: antigravityModel.turns
            }
            let notice = source == .antigravity ? antigravityConversation.notice : source == .navi ? naviNotice : nil
            ConversationTranscriptCard(
                title: source.settingsSection.rawValue,
                turns: turns,
                status: chatStatus(source),
                codexUsage: source == .codex ? snapshot : nil,
                foreground: cardForeground,
                background: cardBackground,
                fontSize: fontSize,
                selectsText: $transcriptModel.selectsText,
                notice: notice,
                onRefreshReply: refreshReply,
                canRefreshReply: source == .antigravity ? antigravityConversation.canRefreshReply : naviConversation.canRefreshReply,
                onClose: { onTranscriptVisibilityChanged(nil) },
                onFocusTranscript: {
                    codexComposerFocused = false
                    workBuddyComposerFocused = false
                    dshComposerFocused = false
                    naviComposerFocused = false
                    antigravityComposerFocused = false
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
        Task { @MainActor in
            do {
                try await naviConversation.checkDesktopConversation()
                if workspace.open(application) {
                    onActionTriggered()
                } else {
                    naviModel.errorMessage = "无法打开本机 Navi 桌面端"
                    onTranscriptVisibilityChanged(.navi)
                }
            } catch {
                naviModel.errorMessage = error.localizedDescription
                onTranscriptVisibilityChanged(.navi)
            }
        }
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

    private func chatAttachmentBinding(_ source: WorkspaceTranscriptSource) -> Binding<WorkspaceAttachmentDraft>? {
        switch source {
        case .codex: $codexDispatchModel.attachmentDraft
        case .dsh: $dshConversation.attachmentDraft
        case .navi: $naviModel.attachmentDraft
        case .workBuddy, .muse, .antigravity: nil
        }
    }

    private var codexInput: some View {
        WorkspaceFileChatComposer(
            title: "Codex", placeholder: "给 Codex 发消息…", foreground: cardForeground,
            fontSize: preferences.fontSize(for: .codex), inputEnabled: true,
            canSend: codexDispatchModel.directory != nil && !codexDispatchModel.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            isSending: codexDispatchModel.isSending, isStopping: codexDispatchModel.isStopping,
            text: $codexDispatchModel.draft, isFocused: $codexComposerFocused, attachments: $codexDispatchModel.attachmentDraft,
            chooseAttachments: { onChooseChatAttachments(.codex) },
            requestFocus: { chatComposerFocusRequest = .codex },
            send: submitCodexDraft, stop: {
                codexDispatchModel.isStopping = true
                codexDispatchModel.replyStatus = "正在停止…"
                codexDispatchModel.chatControl?.stop()
            }
        )
    }

    private func fileComposer(
        _ source: WorkspaceTranscriptSource,
        model: ChatModelDispatchModel,
        focused: Binding<Bool>,
        enabled: Bool,
        canSubmit: Bool,
        placeholder: String,
        send: @escaping (String, [URL]) -> Bool,
        stop: @escaping () -> Void
    ) -> some View {
        let prompt = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSend = canSubmit && !model.isSending && !prompt.isEmpty
        return WorkspaceFileChatComposer(
            title: source == .dsh ? "DSH" : "Navi", placeholder: placeholder, foreground: cardForeground,
            fontSize: preferences.fontSize(for: source.fontApplication), inputEnabled: enabled,
            canSend: canSend, isSending: model.isSending, isStopping: model.isStopping,
            text: Binding(get: { model.draft }, set: { model.draft = $0 }), isFocused: focused,
            attachments: Binding(get: { model.attachmentDraft }, set: { model.attachmentDraft = $0 }),
            chooseAttachments: { onChooseChatAttachments(source) },
            requestFocus: { chatComposerFocusRequest = source },
            send: {
                let draft = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard canSubmit, !model.isSending, !draft.isEmpty else { return }
                if send(draft, model.attachmentDraft.files) {
                    model.draft = ""
                    model.attachmentDraft.clear()
                }
            },
            stop: stop
        )
    }

    private func newCodexConversation() {
        if visibleTranscript == .codex { onTranscriptVisibilityChanged(nil) }
        codexDispatchModel.resetConversation()
        codexComposerFocused = true
    }

    private func submitCodexDraft() {
        let message = codexDispatchModel.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, codexDispatchModel.directory != nil, !codexDispatchModel.isSending else { return }
        let attachments = codexDispatchModel.attachmentDraft.files
        codexDispatchModel.draft = ""
        codexDispatchModel.attachmentDraft.clear()
        Task { @MainActor in
            if await !onSendCodex(message, attachments) {
                if codexDispatchModel.draft.isEmpty { codexDispatchModel.draft = message }
                codexDispatchModel.attachmentDraft.restore(attachments)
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

    private func collectionStatus(_ row: CollectionStatusModel.Row?, showsPending: Bool) -> some View {
        let fontSize = row?.fontApplication.map { preferences.fontSize(for: $0) } ?? .standard
        return HStack(spacing: 7) {
            if let row {
                let presentation = CollectionDropPresentation(row.state, queueProgress: row.queueProgress)
                if row.state.showsProgressIndicator {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: collectionStatusSymbol(for: row.state))
                        .foregroundStyle(collectionStatusColor(for: row.state))
                }
                Text(presentation.title)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if !presentation.detail.isEmpty {
                    Text(presentation.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            if showsPending, let preview = collectionStatusModel.pendingPreviews.first {
                if collectionStatusModel.pendingPreviews.count == 1 {
                    Button("待确认") { onOpenCollectionPreview(preview.id) }
                        .fixedSize()
                        .help(preview.title)
                        .accessibilityIdentifier("workspace-collection-pending")
                } else {
                    Menu("待确认（\(collectionStatusModel.pendingPreviews.count)）") {
                        ForEach(collectionStatusModel.pendingPreviews) { item in
                            Button(item.title) { onOpenCollectionPreview(item.id) }
                        }
                    }
                    .fixedSize()
                    .accessibilityIdentifier("workspace-collection-pending")
                }
            }
        }
        .controlSize(.small)
        .font(.system(size: fontSize.points(12), weight: .medium))
        .frame(height: NotchCardLayout.collectionStatusContentHeight, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func collectionStatusSymbol(for state: CollectionDropState) -> String {
        switch state {
        case .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu, .taskAdded, .transcriptionReady:
            "checkmark.circle.fill"
        case .savedLinkOnly, .failed, .failedWithMessage, .unconfirmed, .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured, .clipboardRouteDisabled:
            "exclamationmark.triangle.fill"
        case .taskInputUnavailable, .noActionableTask, .imageTextNotFound, .unreadableImage, .taskFailed, .transcriptionFailed:
            "exclamationmark.triangle.fill"
        case .readyTask, .recognizingTask:
            "sparkles"
        case .idle, .ready, .notConfigured, .invalidLink, .submitting, .transcribing:
            "link"
        }
    }

    private func collectionStatusColor(for state: CollectionDropState) -> Color {
        switch state {
        case .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu, .taskAdded, .transcriptionReady:
            .green
        case .savedLinkOnly, .failed, .failedWithMessage, .unconfirmed, .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured, .clipboardRouteDisabled:
            .orange
        case .taskInputUnavailable, .noActionableTask, .imageTextNotFound, .unreadableImage, .taskFailed, .transcriptionFailed:
            .orange
        case .idle, .ready, .readyTask, .recognizingTask, .notConfigured, .invalidLink, .submitting, .transcribing:
            .secondary
        }
    }

    private var dshComposer: some View {
        let enabled = dshConversation.modelName != nil
        return fileComposer(
            .dsh, model: dshConversation, focused: $dshComposerFocused, enabled: enabled,
            canSubmit: enabled && !dshChatModel.isOpeningDesktop,
            placeholder: enabled ? "给 DSH 发消息…" : "配置 DSH CLI 后开始对话",
            send: { prompt, attachments in
                let sent = dshChatModel.send(prompt, attachments: attachments)
                if sent || dshConversation.errorMessage != nil { onTranscriptVisibilityChanged(.dsh) }
                return sent
            },
            stop: dshChatModel.stop
        )
        .accessibilityIdentifier("nexus-dsh-composer")
    }

    private var workBuddyComposer: some View {
        ChatModelComposer(
            model: workBuddyConversation,
            isFocused: $workBuddyComposerFocused,
            onSend: sendWorkBuddy,
            onStop: workBuddyModel.stop,
            title: PopupWorkspaceSettingsSection.workBuddy.rawValue,
            fontSize: preferences.fontSize(for: .workBuddy),
            inputPlaceholder: "给 CodeBuddy 发消息…",
            unavailablePlaceholder: "CodeBuddy CLI 可用后开始对话"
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
                    prompt: composerFocused ? nil : Text("添加任务…")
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
                .stroke(focused ? workspaceAccent.opacity(0.35) : .clear, lineWidth: 1)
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
        if preferences.notesProvider == .obsidian { return notionConnectionModel.obsidianStatus }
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

    private var calendarStatuses: [(provider: WorkspaceCalendarProvider, status: WorkspaceStatusDetail)] {
        WorkspaceCalendarProvider.allCases.filter { preferences.activeCalendarProviders.contains($0) }.map {
            ($0, calendarStatus(for: $0))
        }
    }

    private func calendarStatus(for provider: WorkspaceCalendarProvider) -> WorkspaceStatusDetail {
        switch provider {
        case .weComCLI:
            return cliCalendarStatus
        case .local:
            if localCalendarModel.isRequestingAccess { return .init(state: .busy, detail: "正在请求日历授权…") }
            guard localCalendarModel.canRead else {
                if let message = localCalendarModel.errorMessage { return .init(state: .error, detail: message) }
                return .init(state: .unconfigured, detail: "授权访问本地日历")
            }
            guard !preferences.localCalendarSourceIDs.isEmpty else {
                return .init(state: .unconfigured, detail: "选择本地日历")
            }
            if let message = localCalendarModel.calendarMessage { return .init(state: .error, detail: message) }
        case .weCom:
            if weComCalendarModel.isConnecting || weComCalendarModel.isRefreshing {
                let detail = weComCalendarModel.hasAgendaPreview ? "正在补齐其他日程…" : "正在同步日程…"
                return .init(state: .busy, detail: detail)
            }
            if weComCalendarModel.needsCredentials {
                return .init(state: .unconfigured, detail: "填写企微日历同步凭证")
            }
            guard !preferences.weComCalendarSourceIDs.isEmpty else {
                return .init(state: .unconfigured, detail: "选择企微日历")
            }
            if let message = weComCalendarModel.calendarMessage {
                if weComCalendarModel.lastSyncedAt != nil {
                    return .init(state: .warning, detail: message)
                }
                if weComCalendarModel.hasAgendaPreview {
                    return .init(state: .warning, detail: "\(message) · 已显示可用日程")
                }
                return .init(state: .error, detail: message)
            }
            if weComCalendarModel.lastSyncedAt != nil,
               WorkspaceCalendarAgenda(events: weComCalendarModel.events, now: calendarNow).isEmpty {
                return .init(state: .ready, detail: weComCalendarEmptyMessage)
            }
        }
        return .init(state: .ready, detail: "日程可用")
    }

    private var cliCalendarStatus: WorkspaceStatusDetail {
        guard weComCLICalendarModel.isConnected else {
            return .init(state: .unconfigured, detail: "授权企微 CLI 日历")
        }
        guard preferences.weComCLICalendarSourceID != nil else {
            return .init(state: .unconfigured, detail: "选择企微 CLI 日历")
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

    private var codexStatus: WorkspaceStatusDetail {
        guard codexDispatchModel.directory != nil else {
            return .init(state: .unconfigured, detail: "尚未配置工作目录")
        }
        guard NexusEdition.current == .beta else {
            return .init(state: .ready, detail: "已配置工作目录")
        }
        guard preferences.codexUsageEnabled else {
            return .init(state: .unconfigured, detail: "尚未启用 Codex")
        }
        switch model.state {
        case .loading: return .init(state: .busy, detail: "正在检查本机 Codex")
        case .loaded: return .init(state: .ready, detail: "可读取本机 Codex 额度")
        case let .failed(_, message): return .init(state: .warning, detail: message)
        }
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

private struct WorkspaceNoteButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Appearance(configuration: configuration)
    }

    private struct Appearance: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.colorScheme) private var colorScheme
        @State private var isHovered = false

        private var fillOpacity: Double {
            if configuration.isPressed { return colorScheme == .dark ? 0.23 : 0.13 }
            if isHovered { return colorScheme == .dark ? 0.16 : 0.085 }
            return colorScheme == .dark ? 0.09 : 0.045
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6)
            configuration.label
                .padding(.leading, 6)
                .padding(.trailing, 8)
                .frame(height: NotchCardLayout.quickCaptureRowHeight)
                .background(Color.primary.opacity(fillOpacity), in: shape)
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.24 : 0.13), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }
    }
}
