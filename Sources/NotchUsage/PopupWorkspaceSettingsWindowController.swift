import AppKit
import Combine
import SwiftUI
import NotchUsageCore

enum TickTickConnectionState: Equatable {
    case unconfigured
    case checking
    case connected
    case reconnectRequired

    var title: String {
        switch self {
        case .unconfigured:
            "未配置"
        case .checking:
            "正在检查"
        case .connected:
            "已连接"
        case .reconnectRequired:
            "需要重新连接"
        }
    }

    var detail: String {
        switch self {
        case .unconfigured:
            "尚未配置滴答清单 Open API Token。"
        case .checking:
            "正在验证本机保存的连接。"
        case .connected:
            "可读取滴答清单任务。"
        case .reconnectRequired:
            "请重新配置滴答清单 Open API Token。"
        }
    }
}

extension WorkBuddyConnectionState {
    var cardText: String {
        switch self {
        case .unchecked:
            "尚未检测本机 CLI"
        case .checking:
            "正在检测本机 CLI…"
        case let .available(version):
            "本机 CLI 可用 · \(version)"
        case let .unavailable(message):
            message
        }
    }
}

@MainActor
private final class PopupWorkspaceSettingsModel: ObservableObject {
    @Published var preferences: PopupWorkspacePreferences
    @Published var codexConnectionState: CodexConnectionState
    @Published var workBuddyConnectionState: WorkBuddyConnectionState
    @Published var tickTickConnectionState: TickTickConnectionState
    @Published var sidebar = PopupWorkspaceSettingsSidebarState()

    var selectedSection: PopupWorkspaceSettingsSection { sidebar.selectedSection }

    init(
        preferences: PopupWorkspacePreferences,
        codexConnectionState: CodexConnectionState,
        workBuddyConnectionState: WorkBuddyConnectionState,
        tickTickConnectionState: TickTickConnectionState
    ) {
        self.preferences = preferences
        self.codexConnectionState = codexConnectionState
        self.workBuddyConnectionState = workBuddyConnectionState
        self.tickTickConnectionState = tickTickConnectionState
    }

    func openSection(_ section: PopupWorkspaceSettingsSection) {
        sidebar.openSection(section)
    }
}

@MainActor
final class PopupWorkspaceSettingsWindowController: NSWindowController {
    private let model: PopupWorkspaceSettingsModel
    private var hasPositionedWindow = false
    private var hasPresentedWindow = false

    init(
        initialPreferences: PopupWorkspacePreferences,
        museChatModel: MuseChatModel,
        dshChatModel: DSHChatModel,
        antigravityConversation: AntigravityConversation,
        localCalendarModel: LocalCalendarModel,
        weComCalendarModel: WeComCalendarModel,
        weComCLICalendarModel: WeComCLICalendarModel,
        codexConnectionState: CodexConnectionState,
        workBuddyConnectionState: WorkBuddyConnectionState,
        tickTickConnectionState: TickTickConnectionState,
        onPreferencesChanged: @escaping (PopupWorkspacePreferences) -> Void,
        onSelectCodexDefaultDirectory: @escaping () -> Void,
        onTestCodexConnection: @escaping () -> Void,
        onTestWorkBuddyConnection: @escaping () -> Void,
        onSharedModelConfigurationChanged: @escaping () -> Void,
        onConfigureTickTick: @escaping () -> Void,
        onMeetingNotesShortcutChanged: @escaping (NotionMeetingNotesShortcut) -> Bool,
        onNoteShortcutChanged: @escaping (NotionMeetingNotesShortcut) -> Bool,
        quickCaptureModel: QuickCaptureModel,
        onNotionConfigurationChanged: @escaping () -> Void,
        collectionDestinationStore: any CollectionDestinationStoring,
        obsidianStore: FileObsidianCollectionStore,
        onObsidianConfigurationChanged: @escaping () -> Void,
        collectionConfigurationStore: any CollectionConfigurationStoring,
        notionCollectionConfigurationStore: any NotionCollectionConfigurationStoring,
        picGoCollectionConfigurationStore: FilePicGoCollectionConfigurationStore,
        feishuConfigurationStore: FileFeishuConfigurationStore,
        flomoConfigurationStore: FileFlomoConfigurationStore,
        onFeishuConfigurationChanged: @escaping () -> Void,
        notionNoteConfigurationStore: any NotionMeetingNotesConfigurationStoring,
        notionMeetingNotesConfigurationStore: any NotionMeetingNotesConfigurationStoring,
        notionQuickCaptureConfigurationStore: any NotionMeetingNotesConfigurationStoring,
        onDisconnect: @escaping () -> Void,
        errorLog: NexusErrorLog,
        onDownloadErrorLog: @escaping () -> Void
    ) {
        let model = PopupWorkspaceSettingsModel(
            preferences: initialPreferences,
            codexConnectionState: codexConnectionState,
            workBuddyConnectionState: workBuddyConnectionState,
            tickTickConnectionState: tickTickConnectionState
        )
        self.model = model
        let view = PopupWorkspaceSettingsView(
            model: model,
            museChatModel: museChatModel,
            dshChatModel: dshChatModel,
            antigravityConversation: antigravityConversation,
            localCalendarModel: localCalendarModel,
            weComCalendarModel: weComCalendarModel,
            weComCLICalendarModel: weComCLICalendarModel,
            onPreferencesChanged: onPreferencesChanged,
            onSelectCodexDefaultDirectory: onSelectCodexDefaultDirectory,
            onTestCodexConnection: onTestCodexConnection,
            onTestWorkBuddyConnection: onTestWorkBuddyConnection,
            onSharedModelConfigurationChanged: onSharedModelConfigurationChanged,
            onConfigureTickTick: onConfigureTickTick,
            onMeetingNotesShortcutChanged: onMeetingNotesShortcutChanged,
            onNoteShortcutChanged: onNoteShortcutChanged,
            quickCaptureModel: quickCaptureModel,
            onNotionConfigurationChanged: onNotionConfigurationChanged,
            collectionDestinationStore: collectionDestinationStore,
            obsidianStore: obsidianStore,
            onObsidianConfigurationChanged: onObsidianConfigurationChanged,
            collectionConfigurationStore: collectionConfigurationStore,
            notionCollectionConfigurationStore: notionCollectionConfigurationStore,
            picGoCollectionConfigurationStore: picGoCollectionConfigurationStore,
            feishuConfigurationStore: feishuConfigurationStore,
            flomoConfigurationStore: flomoConfigurationStore,
            onFeishuConfigurationChanged: onFeishuConfigurationChanged,
            notionNoteConfigurationStore: notionNoteConfigurationStore,
            notionMeetingNotesConfigurationStore: notionMeetingNotesConfigurationStore,
            notionQuickCaptureConfigurationStore: notionQuickCaptureConfigurationStore,
            onDisconnect: onDisconnect,
            errorLog: errorLog,
            onDownloadErrorLog: onDownloadErrorLog
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "\(NexusEdition.current.displayName) · 配置弹出工作台"
        window.isReleasedWhenClosed = false
        let hostingView = NSHostingView(rootView: view)
        hostingView.sizingOptions = []
        window.contentView = hostingView
        super.init(window: window)
        shouldCascadeWindows = false
        WorkspaceAppearanceApplier.apply(initialPreferences.appearance, to: window)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        nil
    }

    func update(
        preferences: PopupWorkspacePreferences,
        codexConnectionState: CodexConnectionState,
        workBuddyConnectionState: WorkBuddyConnectionState,
        tickTickConnectionState: TickTickConnectionState
    ) {
        model.preferences = preferences
        model.codexConnectionState = codexConnectionState
        model.workBuddyConnectionState = workBuddyConnectionState
        model.tickTickConnectionState = tickTickConnectionState
        if let window {
            WorkspaceAppearanceApplier.apply(preferences.appearance, to: window)
        }
    }

    func show(section: PopupWorkspaceSettingsSection?) {
        if let section {
            if hasPresentedWindow {
                model.openSection(section)
            } else {
                model.sidebar = PopupWorkspaceSettingsSidebarState(selectedSection: section)
            }
        }
        hasPresentedWindow = true
        positionWindowIfNeeded()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func screenParametersDidChange(_ notification: Notification) {
        guard window?.isVisible == true else { return }
        positionWindowIfNeeded()
    }

    private func positionWindowIfNeeded() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let screens = NSScreen.screens
        let pointer = NSEvent.mouseLocation
        let target = screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main ?? screens.first
        guard let visibleFrame = target?.visibleFrame, !visibleFrame.isEmpty else { return }
        let frame = PopupWorkspaceSettingsWindowLayout.frame(
            for: window.frame,
            isFirstPresentation: !hasPositionedWindow,
            visibleFrames: screens.map(\.visibleFrame),
            targetVisibleFrame: visibleFrame
        )
        hasPositionedWindow = true

        // 小屏的可用高度还要扣除标题栏，避免固定的内容下限把窗口撑出屏幕。
        let content = window.contentRect(forFrameRect: frame)
        let minimum = NSSize(width: min(700, content.width), height: min(500, content.height))
        if window.contentMinSize != minimum {
            window.contentMinSize = minimum
        }
        if frame != window.frame {
            window.setFrame(frame, display: window.isVisible)
        }
    }
}

private struct PopupWorkspaceSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: PopupWorkspaceSettingsModel
    let museChatModel: MuseChatModel
    let dshChatModel: DSHChatModel
    let antigravityConversation: AntigravityConversation
    let localCalendarModel: LocalCalendarModel
    let weComCalendarModel: WeComCalendarModel
    let weComCLICalendarModel: WeComCLICalendarModel
    let onPreferencesChanged: (PopupWorkspacePreferences) -> Void
    let onSelectCodexDefaultDirectory: () -> Void
    let onTestCodexConnection: () -> Void
    let onTestWorkBuddyConnection: () -> Void
    let onSharedModelConfigurationChanged: () -> Void
    let onConfigureTickTick: () -> Void
    let onMeetingNotesShortcutChanged: (NotionMeetingNotesShortcut) -> Bool
    let onNoteShortcutChanged: (NotionMeetingNotesShortcut) -> Bool
    let quickCaptureModel: QuickCaptureModel
    let onNotionConfigurationChanged: () -> Void
    let collectionDestinationStore: any CollectionDestinationStoring
    let obsidianStore: FileObsidianCollectionStore
    let onObsidianConfigurationChanged: () -> Void
    let collectionConfigurationStore: any CollectionConfigurationStoring
    let notionCollectionConfigurationStore: any NotionCollectionConfigurationStoring
    let picGoCollectionConfigurationStore: FilePicGoCollectionConfigurationStore
    let feishuConfigurationStore: FileFeishuConfigurationStore
    let flomoConfigurationStore: FileFlomoConfigurationStore
    let onFeishuConfigurationChanged: () -> Void
    let notionNoteConfigurationStore: any NotionMeetingNotesConfigurationStoring
    let notionMeetingNotesConfigurationStore: any NotionMeetingNotesConfigurationStoring
    let notionQuickCaptureConfigurationStore: any NotionMeetingNotesConfigurationStoring
    let onDisconnect: () -> Void
    let errorLog: NexusErrorLog
    let onDownloadErrorLog: () -> Void
    @State private var confirmsTickTickDisconnect = false

    private var paletteColors: WorkspacePaletteColors? {
        model.preferences.palette.colors(for: colorScheme)
    }

    var body: some View {
        ScrollViewReader { proxy in
            HStack(spacing: 0) {
                WorkspaceSettingsSidebar(state: $model.sidebar) { section in
                    if section == model.selectedSection {
                        proxy.scrollTo("settings-page-top", anchor: .top)
                    }
                    model.openSection(section)
                }
                .background(paletteColors?.sidebar ?? Color(nsColor: .controlBackgroundColor))
                Divider()
                settingsPage
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(paletteColors?.surface ?? .clear)
        .workspacePalette(paletteColors)
    }

    private var settingsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.selectedSection.rawValue)
                        .font(.title2.weight(.semibold))
                    Text(model.selectedSection.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                sectionContent
                if model.selectedSection.sidebarGroup == .aiPlatforms || model.selectedSection == .sharedModel {
                    AIPlatformConnectionGuide(platform: model.selectedSection)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .id("settings-page-top")
        }
        .id(model.selectedSection)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch model.selectedSection {
        case .display:
            WorkspaceDisplaySettingsView(preferences: preferenceBinding(\.self))
        case .sharedModel:
            SharedModelSettingsView(onConfigurationChanged: onSharedModelConfigurationChanged)
        case .permissions:
            WorkspacePermissionSettingsView(localCalendar: localCalendarModel) { model.openSection($0) }
        case .codex:
            CodexSettingsView(
                preferences: preferenceBinding(\.self),
                connection: model.codexConnectionState,
                testConnection: onTestCodexConnection,
                selectDirectory: onSelectCodexDefaultDirectory
            )
        case .dsh:
            DSHChatSettingsView(
                model: dshChatModel,
                displayDetail: model.preferences.conversationDisplayDetail(for: .dsh),
                showsComposer: Binding(
                    get: { model.preferences.dshChatEnabled },
                    set: { enabled in updatePreferences { $0.setDSHChatEnabled(enabled) } }
                )
            )
        case .muse:
            MuseSettingsView(
                model: museChatModel,
                displayDetail: model.preferences.conversationDisplayDetail(for: .muse),
                showsComposer: preferenceBinding(\.museComposerEnabled)
            )
        case .navi:
            NaviSettingsView(
                preferences: model.preferences,
                onChange: { enabled in updatePreferences { $0.setNaviComposerEnabled(enabled) } },
                openPermissions: { model.openSection(.permissions) }
            )
        case .antigravity:
            AntigravitySettingsView(
                conversation: antigravityConversation,
                preferences: model.preferences,
                onChange: { enabled in updatePreferences { $0.setAntigravityComposerEnabled(enabled) } }
            )
        case .workBuddy:
            workBuddySettingsSection
        case .tickTick:
            tickTickSettingsSection
        case .calendar:
            WorkspaceCalendarSettingsView(
                localModel: localCalendarModel,
                weComModel: weComCalendarModel,
                weComCLIModel: weComCLICalendarModel,
                providers: preferenceBinding(\.calendarProviders),
                enabled: preferenceBinding(\.calendarEnabled),
                localSourceIDs: preferenceBinding(\.localCalendarSourceIDs),
                weComSourceIDs: preferenceBinding(\.weComCalendarSourceIDs),
                weComCLISourceID: preferenceBinding(\.weComCLICalendarSourceID),
                openPermissions: { model.openSection(.permissions) }
            )
        case .paste:
            WorkspacePasteSettingsView(
                routing: preferenceBinding(\.pasteRouting),
                webCollectionEnabled: model.preferences.webCollectionEnabled,
                openSection: { model.openSection($0) }
            )
        case .collection:
            collectionSettingsSection
        case .notes:
            WorkspaceNotesSettingsView(
                captureModel: quickCaptureModel,
                saveShortcut: preferenceBinding(\.quickCaptureSaveShortcut),
                notesProvider: preferenceBinding(\.notesProvider),
                shortcuts: .init(meetingRecord: model.preferences.notionMeetingNotesShortcut, note: model.preferences.notionNoteShortcut),
                loadNoteTargets: { noteTargets(for: $0) },
                onOpenService: { model.openSection($0) },
                onMeetingShortcutChanged: onMeetingNotesShortcutChanged,
                onNoteShortcutChanged: onNoteShortcutChanged
            )
        case .notion:
            NotionConfigurationView(
                notesStore: notionNoteConfigurationStore,
                meetingStore: notionMeetingNotesConfigurationStore,
                captureStore: notionQuickCaptureConfigurationStore,
                collectionStore: notionCollectionConfigurationStore,
                onConfigurationChanged: {
                    quickCaptureModel.refreshTargets()
                    onNotionConfigurationChanged()
                }
            )
        case .obsidian:
            ObsidianConfigurationView(
                store: obsidianStore,
                onConfigurationChanged: {
                    quickCaptureModel.refreshTargets()
                    onObsidianConfigurationChanged()
                },
                openCollection: { model.openSection(.collection) },
                openNotes: { model.openSection(.notes) }
            )
        case .feishu:
            FeishuConfigurationView(
                store: feishuConfigurationStore,
                onConfigurationChanged: {
                    quickCaptureModel.refreshTargets()
                    onFeishuConfigurationChanged()
                }
            )
        case .flomo:
            FlomoConfigurationView(store: flomoConfigurationStore)
        case .cubox:
            CollectionConfigurationView(store: collectionConfigurationStore)
        case .appearance:
            WorkspaceAppearanceSettingsView(preferences: preferenceBinding(\.self))
        case .support:
            supportSection
        }
    }

    private func noteTargets(for provider: WorkspaceNotesProvider) -> WorkspaceNotesDestinationSummary {
        switch provider {
        case .notion:
            .init(notionNote: try? notionNoteConfigurationStore.load(),
                  notionMeeting: try? notionMeetingNotesConfigurationStore.load())
        case .obsidian:
            .init(obsidian: try? obsidianStore.load())
        case .feishu:
            .init(feishu: try? feishuConfigurationStore.load())
        }
    }

    private var workBuddySettingsSection: some View {
        AIPlatformSettings(
            title: "在工作台显示 CodeBuddy 对话",
            displayDetail: model.preferences.conversationDisplayDetail(for: .workBuddy),
            isDisplayed: preferenceBinding(\.workBuddyStatusEnabled),
            connection: model.workBuddyConnectionState.settingsSummary
        ) {
            Button("测试并刷新", action: onTestWorkBuddyConnection)
                .buttonStyle(.borderedProminent)
                .disabled(model.workBuddyConnectionState == .checking)
                .accessibilityLabel("测试并刷新 CodeBuddy CLI 版本")
                .help("仅执行 codebuddy --version，不读取积分、账号、Cookie 或登录态。")
        } options: {
            SettingsListGroup(title: "对话设置") {
                WorkspaceDefaultModelPicker(
                    platform: PopupWorkspaceSettingsSection.workBuddy.rawValue,
                    selection: preferenceBinding(\.workBuddyDefaultModel),
                    autoLoad: NexusEdition.current.allowsAutomaticDiscovery(isEnabled: model.preferences.workBuddyStatusEnabled)
                ) {
                    try await WorkBuddyModelCatalog().fetch()
                }
            }
        }
    }

    private var tickTickSettingsSection: some View {
        let isDisplayed = model.preferences.tickTickTasksEnabled
        let connection = model.tickTickConnectionState

        return VStack(alignment: .leading, spacing: 22) {
            SettingsPrimaryControl(
                title: "在工作台显示滴答任务",
                detail: isDisplayed ? nil : "滴答任务已隐藏，日期范围、逾期任务和快速添加的设置会保留。"
            ) {
                Toggle("在工作台显示滴答任务", isOn: preferenceBinding(\.tickTickTasksEnabled))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            SettingsListGroup(title: "连接") {
                SettingsDetailRow(symbol: "link", title: "配置 Token 与默认清单", detail: connection.detail,
                                  status: connection.title, active: connection == .connected,
                                  statusColor: tickTickConnectionStatusColor, detailLineLimit: 2,
                                  action: onConfigureTickTick)
                if connection != .unconfigured {
                    SettingsRowDivider()
                    SettingsControlRow(symbol: "link.badge.minus", title: "断开连接",
                                       detail: "从本机移除 Token 和默认清单设置。", active: false, detailLineLimit: 2) {
                        Button("断开", role: .destructive) { confirmsTickTickDisconnect = true }
                            .accessibilityLabel("断开滴答清单")
                    }
                }
            }

            SettingsListGroup(title: "工作台任务") {
                SettingsControlRow(symbol: "calendar", title: "待办日期范围",
                                   detail: "从今天算起，按日期从近到远排列。", active: isDisplayed, detailLineLimit: 2) {
                    Picker("待办日期范围", selection: preferenceBinding(\.tickTickTaskRange)) {
                        ForEach(TickTickTaskRange.allCases, id: \.self) { range in
                            Text(range.title).tag(range)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(!isDisplayed)
                }
                SettingsRowDivider()
                SettingsControlRow(symbol: "clock.badge.exclamationmark", title: "显示逾期任务",
                                   detail: "将日期早于今天的未完成任务纳入列表。", active: isDisplayed, detailLineLimit: 2) {
                    Toggle("显示逾期任务", isOn: preferenceBinding(\.tickTickIncludesOverdue))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!isDisplayed)
                }
                SettingsRowDivider()
                SettingsControlRow(symbol: "plus.circle", title: "快速添加任务",
                                   detail: "在工作台显示快速添加入口。", active: isDisplayed, detailLineLimit: 2) {
                    Toggle("快速添加任务", isOn: preferenceBinding(\.quickAddEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!isDisplayed)
                }
            }
        }
        .alert("断开滴答清单？", isPresented: $confirmsTickTickDisconnect) {
            Button("取消", role: .cancel) {}
            Button("断开连接", role: .destructive, action: onDisconnect)
        } message: {
            Text("Nexus 将移除本机的 Token 和默认清单设置。滴答清单中的任务会保留。")
        }
    }

    private var collectionSettingsSection: some View {
        WebCollectionSettingsView(
            isEnabled: preferenceBinding(\.webCollectionEnabled),
            routing: preferenceBinding(\.pasteRouting),
            defaultMode: preferenceBinding(\.douyinSpeechMode),
            destinationStore: collectionDestinationStore,
            picGoStore: picGoCollectionConfigurationStore,
            loadLocation: collectionLocation,
            openService: { model.openSection($0) }
        )
    }

    private func collectionLocation(_ destination: CollectionDestination) -> String? {
        switch destination {
        case .disabled:
            return nil
        case .notion:
            guard let target = try? notionCollectionConfigurationStore.load(), target.isReady else { return nil }
            return target.dataSourceTitle.isEmpty ? "已设置收藏数据库" : target.dataSourceTitle
        case .obsidian:
            return (try? obsidianStore.load())?.displayName
        case .feishu:
            guard let target = try? feishuConfigurationStore.load(), target.collectionDocumentsEnabled else { return nil }
            return target.personalFolderName(for: .collection) ?? "已设置收藏文件夹"
        case .cubox:
            guard let target = try? collectionConfigurationStore.load() else { return nil }
            return target.folder ?? "默认收藏夹"
        }
    }

    private var supportSection: some View {
        VStack(alignment: .leading, spacing: 22) {
            NexusUpdateSettingsView()
            VStack(alignment: .leading, spacing: 9) {
                NexusErrorLogSettingsView(log: errorLog, onDownload: onDownloadErrorLog)
                Text("日志不会自动上传。")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var tickTickConnectionStatusColor: Color {
        switch model.tickTickConnectionState {
        case .connected:
            .green
        case .checking:
            .secondary
        case .unconfigured, .reconnectRequired:
            .orange
        }
    }

    private func preferenceBinding<Value>(
        _ keyPath: WritableKeyPath<PopupWorkspacePreferences, Value>
    ) -> Binding<Value> {
        Binding(
            get: { model.preferences[keyPath: keyPath] },
            set: { value in updatePreferences { $0[keyPath: keyPath] = value } }
        )
    }

    private func updatePreferences(_ mutate: (inout PopupWorkspacePreferences) -> Void) {
        var preferences = model.preferences
        mutate(&preferences)
        model.preferences = preferences
        onPreferencesChanged(preferences)
    }
}

private struct WorkspaceSettingsSidebar: View {
    @Environment(\.workspaceAccent) private var accent
    @State private var hoveredGroup: PopupWorkspaceSettingsSidebarGroup?
    @Binding var state: PopupWorkspaceSettingsSidebarState
    let onSelect: (PopupWorkspaceSettingsSection) -> Void

    var body: some View {
        let results = state.searchResults
        let revealRequestID = state.isSearching ? nil : state.revealRequestID
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("搜索设置", text: $state.search)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        if let first = state.searchResults.first {
                            onSelect(first)
                        }
                    }
                if !state.search.isEmpty {
                    Button { state.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清空搜索")
                }
            }
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .padding([.horizontal, .top], 12)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if state.isSearching && results.isEmpty {
                            Text("未找到匹配的设置").font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(PopupWorkspaceSettingsSidebarGroup.allCases) { group in
                            let sections = state.visibleSections(in: group)
                            if !state.isSearching || !sections.isEmpty {
                                if state.isSearching {
                                    Text(group.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.top, group == results.first?.sidebarGroup ? 0 : 8)
                                        .accessibilityAddTraits(.isHeader)
                                } else {
                                    groupButton(group).id(group)
                                }
                                ForEach(sections) { section in
                                    sectionButton(section).id(section)
                                }
                            }
                        }
                    }
                    .padding(12)
                }
                .task(id: revealRequestID) {
                    guard let revealRequestID else { return }
                    // 等新展开的条目进入布局后再定位。
                    await Task.yield()
                    guard !Task.isCancelled, state.revealRequestID == revealRequestID, !state.isSearching else { return }
                    let section = state.selectedSection
                    if state.expandedGroups.contains(section.sidebarGroup) {
                        proxy.scrollTo(section)
                    } else {
                        proxy.scrollTo(section.sidebarGroup)
                    }
                }
            }
        }
        .frame(width: 190)
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func groupButton(_ group: PopupWorkspaceSettingsSidebarGroup) -> some View {
        let expanded = state.expandedGroups.contains(group)
        let currentSection = !expanded && state.selectedSection.sidebarGroup == group ? state.selectedSection : nil
        let backgroundOpacity = currentSection != nil ? 0.18 : (hoveredGroup == group ? 0.06 : 0)
        let accessibilityStatus = currentSection.map { "已收起，当前页面\($0.rawValue)" } ?? (expanded ? "已展开" : "已收起")

        return Button {
            state.toggleGroup(group)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.rawValue).font(.callout.weight(.semibold))
                    if let currentSection {
                        Text(currentSection.rawValue)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                    .accessibilityHidden(true)
            }
            .padding(8)
            .background(accent.opacity(backgroundOpacity), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredGroup = group
            } else if hoveredGroup == group {
                hoveredGroup = nil
            }
        }
        .accessibilityLabel(group.rawValue)
        .accessibilityValue(accessibilityStatus)
    }

    private func sectionButton(_ section: PopupWorkspaceSettingsSection) -> some View {
        let selected = state.selectedSection == section
        return Button {
            onSelect(section)
        } label: {
            HStack(spacing: 8) {
                WorkspaceApplicationIconView(icon: section.sidebarIcon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.rawValue)
                    if let summary = section.sidebarSummary {
                        Text(summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7).fill(accent.opacity(0.18))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
