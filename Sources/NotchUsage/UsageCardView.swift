import Combine
import SwiftUI
import NotchUsageCore

@MainActor
final class UsageCardModel: ObservableObject {
    @Published var state: LoadState = .loading(nil)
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
    @Published var draft = ""

    var composerPresentation: CodexComposerPresentation {
        .resolve(
            replyStatus: replyStatus,
            toolbarStatus: toolbarStatus
        )
    }

    func resetConversation() {
        threadID = nil
        turns = []
        replyStatus = nil
        toolbarStatus = nil
    }
}

@MainActor
final class CollectionStatusModel: ObservableObject {
    @Published var state: CollectionDropState = .idle
    @Published var queueProgress: CollectionQueueProgress?
}

@MainActor
final class NotionConnectionCardModel: ObservableObject {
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
    @ObservedObject var collectionStatusModel: CollectionStatusModel
    @ObservedObject var notionConnectionModel: NotionConnectionCardModel
    @Environment(\.colorScheme) private var colorScheme
    var preferences: PopupWorkspacePreferences
    let onOpenConfiguration: () -> Void
    let onComplete: (TickTickTask) -> Void
    let onOpenTickTickTask: (TickTickTask) -> Void
    let onRefreshTickTick: () -> Void
    let onAdd: (String, String) -> Void
    let onCreateNotionMeetingRecord: () -> Void
    let onCreateNotionNote: () -> Void
    let onCollectClipboard: () -> Void
    let onSendCodex: (String) async -> Bool
    let onSendChatModel: (String) -> Bool
    let onStopChatModel: () -> Void
    let onNewChatModelConversation: () -> Void
    let onOpenChatModelSettings: () -> Void
    let onOpenMuseSettings: () -> Void
    let onActionTriggered: () -> Void
    let onComposerFocusChanged: (Bool) -> Void
    let onActivateChatComposer: () -> Bool
    let onCardHeightChanged: (CGFloat) -> Void
    let onTranscriptVisibilityChanged: (WorkspaceTranscriptSource?) -> Void

    @State private var draft = ""
    @State private var selectedQuickAddProjectID: String?
    @State private var chatComposerFocusRequest: WorkspaceTranscriptSource?
    @FocusState private var composerFocused: Bool
    @FocusState private var codexComposerFocused: Bool
    @FocusState private var chatModelComposerFocused: Bool
    @FocusState private var workBuddyComposerFocused: Bool
    @FocusState private var museComposerFocused: Bool

    init(
        model: UsageCardModel,
        tickTickModel: TickTickCardModel = TickTickCardModel(),
        workBuddyModel: WorkBuddyCardModel = WorkBuddyCardModel(),
        codexDispatchModel: CodexDispatchModel = CodexDispatchModel(),
        transcriptModel: ConversationTranscriptModel = ConversationTranscriptModel(),
        chatModelDispatchModel: ChatModelDispatchModel = ChatModelDispatchModel(),
        museChatModel: MuseChatModel = MuseChatModel(),
        collectionStatusModel: CollectionStatusModel = CollectionStatusModel(),
        notionConnectionModel: NotionConnectionCardModel = NotionConnectionCardModel(),
        preferences: PopupWorkspacePreferences = .default,
        onOpenConfiguration: @escaping () -> Void = {},
        onComplete: @escaping (TickTickTask) -> Void = { _ in },
        onOpenTickTickTask: @escaping (TickTickTask) -> Void = { _ in },
        onRefreshTickTick: @escaping () -> Void = {},
        onAdd: @escaping (String, String) -> Void = { _, _ in },
        onCreateNotionMeetingRecord: @escaping () -> Void = {},
        onCreateNotionNote: @escaping () -> Void = {},
        onCollectClipboard: @escaping () -> Void = {},
        onSendCodex: @escaping (String) async -> Bool = { _ in false },
        onSendChatModel: @escaping (String) -> Bool = { _ in false },
        onStopChatModel: @escaping () -> Void = {},
        onNewChatModelConversation: @escaping () -> Void = {},
        onOpenChatModelSettings: @escaping () -> Void = {},
        onOpenMuseSettings: @escaping () -> Void = {},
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
        self.collectionStatusModel = collectionStatusModel
        self.notionConnectionModel = notionConnectionModel
        self.preferences = preferences.normalized
        self.onOpenConfiguration = onOpenConfiguration
        self.onComplete = onComplete
        self.onOpenTickTickTask = onOpenTickTickTask
        self.onRefreshTickTick = onRefreshTickTick
        self.onAdd = onAdd
        self.onCreateNotionMeetingRecord = onCreateNotionMeetingRecord
        self.onCreateNotionNote = onCreateNotionNote
        self.onCollectClipboard = onCollectClipboard
        self.onSendCodex = onSendCodex
        self.onSendChatModel = onSendChatModel
        self.onStopChatModel = onStopChatModel
        self.onNewChatModelConversation = onNewChatModelConversation
        self.onOpenChatModelSettings = onOpenChatModelSettings
        self.onOpenMuseSettings = onOpenMuseSettings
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

    private var cardLayout: NotchCardLayout {
        NotchCardLayout.resolve(
            preferences: preferences,
            taskCount: visibleTickTickTasks.count,
            hasTickTickMessage: showsSecondaryTickTickMessage,
            showsTickTickContent: showsTickTickContent,
            hasCollectionStatus: collectionStatusModel.state.showsBottomStatus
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
        .onChange(of: chatModelDispatchModel.isSending) { noteReplyCompletion($0, from: .chatModel) }
        .onChange(of: codexDispatchModel.isSending) { noteReplyCompletion($0, from: .codex) }
        .onChange(of: workBuddyConversation.isSending) { noteReplyCompletion($0, from: .workBuddy) }
        .onChange(of: museChatModel.isResponding) { noteReplyCompletion($0, from: .muse) }
    }

    private func workspaceContentHeight(showTranscript: Bool, sideBySide: Bool) -> CGFloat {
        let height = cardLayout.cardHeight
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
        let sections = preferences.workspaceCardSections
        return VStack(alignment: .leading, spacing: NotchCardLayout.cardSectionSpacing) {
            ForEach(sections, id: \.self) { section in
                if section != sections.first {
                    Divider().overlay(cardForeground.opacity(0.18))
                }
                switch section {
                case .aiChat: aiChatSection
                case .tickTick: tickTickSection
                case .notion: notionSection
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(cardForeground)
        .padding(NotchCardLayout.contentPadding)
        .frame(width: NotchCardLayout.cardWidth, height: cardLayout.cardHeight, alignment: .topLeading)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.28) : Color.black.opacity(0.2), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onAppear(perform: reportCardHeight)
        .onChange(of: cardLayout.cardHeight) { _ in
            reportCardHeight()
        }
        .onChange(of: hasFocusedComposer) { onComposerFocusChanged($0) }
        .onChange(of: collectionStatusModel.state) { _ in
            reportCardHeight()
        }
    }

    private var hasFocusedComposer: Bool {
        composerFocused || codexComposerFocused || chatModelComposerFocused || workBuddyComposerFocused || museComposerFocused
    }

    private var configurationButton: some View {
        Button {
            onActionTriggered()
            onOpenConfiguration()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(cardForeground.opacity(0.78))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开 Nexus 配置")
        .accessibilityLabel("打开 Nexus 配置")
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
            HStack(spacing: 8) {
                WorkspaceAIChatTabs(
                    tabs: preferences.visibleConversationSources.map(chatTab),
                    selected: source,
                    onSelect: selectConversation
                )
                if preferences.workspaceCardSections.first == .aiChat { configurationButton }
            }

            Group {
                switch source {
                case .codex: codexInput
                case .chatModel: chatModelComposer
                case .workBuddy: workBuddyComposer
                case .muse: museInput
                }
            }
            .task(id: chatComposerFocusRequest) { await focusRequestedChatComposer(source) }

            groupedChatToolbar(source)
        }
    }

    private func chatTab(_ source: WorkspaceTranscriptSource) -> WorkspaceAIChatTabs.Tab {
        let settings = source.settingsSection
        return .init(id: source, title: settings.rawValue, icon: settings.sidebarIcon, status: chatStatus(source))
    }

    private func chatStatus(_ source: WorkspaceTranscriptSource) -> WorkspaceChatStatus {
        let readyColor: Color
        let detail: String
        switch source {
        case .codex:
            let presentation = codexDispatchModel.composerPresentation
            let isReady = codexDispatchModel.directory != nil
            readyColor = presentation.toolbarStatusText == nil ? (isReady ? .green : .gray) : .red
            detail = presentation.toolbarStatusText ?? presentation.transcriptStatusText
                ?? (isReady ? "可以发送消息" : "尚未配置工作目录")
        case .chatModel:
            let error = chatModelDispatchModel.errorMessage
            readyColor = error == nil ? (chatModelDispatchModel.modelName == nil ? .gray : .green) : .red
            detail = error ?? (chatModelDispatchModel.isSending ? "正在回复…" : chatModelDispatchModel.modelName ?? "尚未配置模型")
        case .workBuddy:
            readyColor = workBuddyConversation.errorMessage == nil ? workBuddyStatusColor : .red
            detail = workBuddyModel.replyStatus ?? workBuddyModel.state.cardText
        case .muse:
            readyColor = museStatusColor
            detail = museChatModel.status
        }
        if isResponding(source) { return .init(color: .orange, detail: detail) }
        if transcriptModel.unreadSources.contains(source) {
            return .init(color: .blue, detail: "有未读更新 · \(detail)")
        }
        return .init(color: readyColor, detail: detail)
    }

    private func isResponding(_ source: WorkspaceTranscriptSource) -> Bool {
        switch source {
        case .codex: codexDispatchModel.isSending
        case .chatModel: chatModelDispatchModel.isSending
        case .workBuddy: workBuddyConversation.isSending
        case .muse: museChatModel.isResponding
        }
    }

    private func hasMessages(_ source: WorkspaceTranscriptSource) -> Bool {
        switch source {
        case .codex: !codexDispatchModel.turns.isEmpty
        case .chatModel: !chatModelDispatchModel.turns.isEmpty
        case .workBuddy: !workBuddyConversation.turns.isEmpty
        case .muse: !museChatModel.transcript.messages.isEmpty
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
        guard onActivateChatComposer() else { return }

        switch source {
        case .codex: codexComposerFocused = true
        case .chatModel: chatModelComposerFocused = true
        case .workBuddy: workBuddyComposerFocused = true
        case .muse: museComposerFocused = true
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
            case .muse:
                EmptyView()
            }
            chatRecordButton(source)
            if source == .codex { openCodexButton }
            if source == .muse { openMuseButton }
            if source == .chatModel {
                Button(action: onOpenChatModelSettings) {
                    Label("配置模型", systemImage: "gearshape")
                }
                .fixedSize()
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.plain)
        .font(.system(size: 11))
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
            Text("Codex").font(.headline)
            chatStatus(.codex)
            Spacer()
            chatRecordButton(.codex)
            openCodexButton
            if selectedConversation == nil && preferences.workspaceCardSections.first == .aiChat {
                configurationButton
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 11))
        .frame(height: NotchCardLayout.compactCodexSummaryHeight)
    }

    private var notionSection: some View {
        VStack(alignment: .leading, spacing: NotchCardLayout.cardSectionSpacing) {
            ForEach(
                NotionQuickSectionLayout.rows(hasCollectionStatus: collectionStatusModel.state.showsBottomStatus),
                id: \.self
            ) { row in
                switch row {
                case .header: notionQuickNoteSectionHeader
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
            .help("新建 Notion 会议记录；录音和转写仍需在 Notion 中确认")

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
            .help("在已配置的 Notion 数据库中使用 New task 模板新建笔记")

            Button(action: onCollectClipboard) {
                Image(systemName: "doc.on.clipboard")
            }
            .buttonStyle(.borderedProminent)
            .frame(width: 32)
            .accessibilityLabel("识别剪贴板中的链接、文字或图片")
            .help("公开网页链接用于收藏。待办识别会把文字发给已配置的模型，图片原图在本机处理。")
        }
        .font(.system(size: 12, weight: .medium))
        .frame(maxWidth: .infinity, minHeight: NotchCardLayout.notionQuickNoteButtonHeight)
    }

    private var notionQuickNoteSectionHeader: some View {
        HStack {
            Text(NotionQuickActionShortcutTarget.sectionTitle)
                .font(.headline)
                .lineLimit(1)
            if let noteActionStatus = notionConnectionModel.noteActionStatus {
                Text(noteActionStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(noteActionStatus)
            }
            Spacer()
            Circle()
                .fill(notionConnectionModel.status.isConnected ? Color.green : Color.gray)
                .frame(width: 8, height: 8)
            if preferences.workspaceCardSections.first == .notion {
                configurationButton
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: NotchCardLayout.notionQuickNoteSectionHeaderHeight, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Notion 快速新建")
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
                .font(.system(size: 9, weight: .semibold, design: .rounded))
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
        MuseComposer(model: museChatModel, isFocused: $museComposerFocused, onOpenSettings: onOpenMuseSettings) {
            guard museChatModel.canSend else { return }
            museChatModel.send()
            if museChatModel.sending { onTranscriptVisibilityChanged(.muse) }
        }
    }

    @ViewBuilder
    private func transcriptCard(_ source: WorkspaceTranscriptSource) -> some View {
        if source == .muse {
            MuseChatView(
                model: museChatModel,
                selectsText: $transcriptModel.selectsText,
                foreground: cardForeground,
                background: colorScheme == .dark ? Color.black : Color.white,
                status: chatStatus(.muse),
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
            }
            ConversationTranscriptCard(
                title: source.settingsSection.rawValue,
                turns: turns,
                status: chatStatus(source),
                codexUsage: source == .codex ? snapshot : nil,
                foreground: cardForeground,
                background: cardBackground,
                selectsText: $transcriptModel.selectsText,
                onClose: { onTranscriptVisibilityChanged(nil) },
                onFocusTranscript: {
                    codexComposerFocused = false
                    chatModelComposerFocused = false
                    workBuddyComposerFocused = false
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
        composerSurface(focused: codexComposerFocused) {
            ZStack(alignment: .leading) {
                if codexDispatchModel.draft.isEmpty {
                    Text("给 Codex 发消息…")
                        .font(.system(size: 13))
                        .foregroundStyle(cardForeground.opacity(colorScheme == .dark ? 0.4 : 0.28))
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TextField("", text: $codexDispatchModel.draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($codexComposerFocused)
                    .onSubmit(submitCodexDraft)
                    .accessibilityLabel("给 Codex 发消息")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            codexComposerAction
        }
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
        codexDispatchModel.draft = ""
        Task { @MainActor in
            if await !onSendCodex(message), codexDispatchModel.draft.isEmpty {
                codexDispatchModel.draft = message
            }
        }
    }

    private var tickTickSection: some View {
        let tasks = visibleTickTickTasks
        return VStack(alignment: .leading, spacing: NotchCardLayout.taskSectionSpacing) {
            HStack {
                Text("滴答清单")
                    .font(.headline)
                if showsTickTickContent, tickTickSnapshot != nil {
                    Text("\(tasks.count) 项")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onRefreshTickTick) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(cardForeground.opacity(0.78))
                        .frame(width: 20, height: NotchCardLayout.taskSectionHeaderHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("刷新滴答清单任务")
                .accessibilityLabel("刷新滴答清单任务")
                Circle()
                    .fill(tickTickStatusColor)
                    .frame(width: 8, height: 8)
                if preferences.workspaceCardSections.first == .tickTick {
                    configurationButton
                }
            }

            if showsTickTickContent {
                if cardLayout.taskViewportHeight > 0 {
                    taskList(tasks)
                }
                if let tickTickMessage, showsSecondaryTickTickMessage {
                    Text(tickTickMessage)
                        .font(.caption2)
                        .foregroundStyle(.orange)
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
        .font(.system(size: 12, weight: .medium))
        .frame(height: NotchCardLayout.collectionStatusContentHeight, alignment: .leading)
    }

    private func collectionStatusSymbol(for state: CollectionDropState) -> String {
        switch state {
        case .submitted, .savedToNotion, .taskAdded:
            "checkmark.circle.fill"
        case .savedLinkOnly, .failed, .unconfirmed, .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured:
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
        case .submitted, .savedToNotion, .taskAdded:
            .green
        case .savedLinkOnly, .failed, .unconfirmed, .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured:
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
            inputPlaceholder: "给对话模型发消息…",
            unavailablePlaceholder: "配置模型后开始对话"
        )
    }

    private var workBuddyComposer: some View {
        ChatModelComposer(
            model: workBuddyConversation,
            isFocused: $workBuddyComposerFocused,
            onSend: sendWorkBuddy,
            onStop: workBuddyModel.stop,
            title: "WorkBuddy",
            inputPlaceholder: "给 WorkBuddy 发消息…",
            unavailablePlaceholder: "WorkBuddy CLI 可用后开始对话"
        )
        .accessibilityIdentifier("nexus-workbuddy-composer")
    }

    private func sendWorkBuddy(_ message: String) -> Bool {
        let sent = workBuddyModel.send(message)
        if sent || workBuddyModel.replyStatus != nil { onTranscriptVisibilityChanged(.workBuddy) }
        return sent
    }

    private func resetWorkBuddyConversation() {
        workBuddyModel.reset()
        if visibleTranscript == .workBuddy { onTranscriptVisibilityChanged(nil) }
    }

    private func taskList(_ tasks: [TickTickTask]) -> some View {
        ScrollView(.vertical, showsIndicators: tasks.count > 3) {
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
                                    .font(.system(size: 14, weight: .semibold))
                                    .lineLimit(1)
                                Text(taskMetadata(task))
                                    .font(.system(size: 11, weight: .medium))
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
                    .frame(maxWidth: .infinity, minHeight: NotchCardLayout.taskRowHeight, maxHeight: NotchCardLayout.taskRowHeight, alignment: .leading)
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
                    .font(.system(size: 13))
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
            .font(.system(size: 12, weight: .medium))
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

    private var museStatusColor: Color {
        switch museChatModel.state {
        case .connected: return .green
        case .opening, .reconnecting, .waitingToRetry: return .orange
        case .authorizationRequired, .unavailable: return .red
        case .disconnected: return .gray
        }
    }

    private var tickTickStatusColor: Color {
        switch tickTickModel.state {
        case .loaded: return .green
        case .failed, .incompatible, .reconnectRequired: return .orange
        case .disconnected, .loading: return .gray
        }
    }

    private var workBuddyStatusColor: Color {
        switch workBuddyModel.state {
        case .available:
            .green
        case .unavailable:
            .orange
        case .unchecked, .checking:
            .gray
        }
    }
}
