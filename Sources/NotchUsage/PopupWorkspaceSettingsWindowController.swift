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
enum CodexConnectionState: Equatable {
    case disabled
    case checking
    case connected
    case unavailable(String)

    var title: String {
        switch self {
        case .disabled:
            "未启用"
        case .checking:
            "正在测试"
        case .connected:
            "已连接"
        case .unavailable:
            "暂时无法更新"
        }
    }

    var detail: String {
        switch self {
        case .disabled:
            "启用工作台中的 Codex 后可测试本机状态。"
        case .checking:
            "正在重新读取本机 Codex 额度状态。"
        case .connected:
            "可读取本机 Codex 额度。"
        case let .unavailable(message):
            "\(message)。不会重启正在运行的 Codex。"
        }
    }

}

enum WorkBuddyConnectionState: Equatable {
    case unchecked
    case checking
    case available(String)
    case unavailable(String)

    var title: String {
        switch self {
        case .unchecked:
            "尚未检测"
        case .checking:
            "正在测试"
        case .available:
            "CLI 可用"
        case .unavailable:
            "暂时无法检测"
        }
    }

    var detail: String {
        switch self {
        case .unchecked:
            "尚未检测本机 CodeBuddy CLI。"
        case .checking:
            "正在执行只读的 CLI 版本检测。"
        case let .available(version):
            "检测到 CodeBuddy CLI \(version)；这不代表账户或积分授权。"
        case let .unavailable(message):
            "\(message)。未读取登录状态或账户数据。"
        }
    }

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
    @Published var selectedSection: PopupWorkspaceSettingsSection = .display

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
}

@MainActor
final class PopupWorkspaceSettingsWindowController: NSWindowController {
    private let model: PopupWorkspaceSettingsModel
    private var hasPositionedWindow = false

    init(
        initialPreferences: PopupWorkspacePreferences,
        museChatModel: MuseChatModel,
        dshChatModel: DSHChatModel,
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
            model.selectedSection = section
        }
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

    private var paletteColors: WorkspacePaletteColors? {
        model.preferences.palette.colors(for: colorScheme)
    }

    var body: some View {
        ScrollViewReader { proxy in
            HStack(spacing: 0) {
                WorkspaceSettingsSidebar(selected: model.selectedSection) { section in
                    if section == model.selectedSection {
                        proxy.scrollTo("settings-page-top", anchor: .top)
                    } else {
                        model.selectedSection = section
                    }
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
            WorkspacePermissionSettingsView(localCalendar: localCalendarModel) { section in
                model.selectedSection = section
            }
        case .codex:
            codexSettingsSection
        case .dsh:
            DSHChatSettingsView(
                model: dshChatModel,
                showsComposer: Binding(
                    get: { model.preferences.dshChatEnabled },
                    set: { enabled in updatePreferences { $0.setDSHChatEnabled(enabled) } }
                )
            )
        case .muse:
            MuseSettingsView(model: museChatModel, showsComposer: preferenceBinding(\.museComposerEnabled))
        case .navi:
            NaviSettingsView(
                preferences: model.preferences,
                onChange: { enabled in updatePreferences { $0.setNaviComposerEnabled(enabled) } },
                openPermissions: { model.selectedSection = .permissions }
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
                openPermissions: { model.selectedSection = .permissions }
            )
        case .paste:
            WorkspacePasteSettingsView(
                routing: preferenceBinding(\.pasteRouting),
                webCollectionEnabled: model.preferences.webCollectionEnabled,
                openSection: { model.selectedSection = $0 }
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
                onOpenService: { model.selectedSection = $0 },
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
                openCollection: { model.selectedSection = .collection },
                openNotes: { model.selectedSection = .notes }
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

    private var codexConnection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Codex 本地状态")
                        .font(.headline)
                    Text(model.codexConnectionState.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(model.codexConnectionState.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(codexConnectionStatusColor)
            }
            Button("测试并刷新", action: onTestCodexConnection)
                .buttonStyle(.borderedProminent)
                .disabled(!canTestCodexConnection)
            Text("仅读取 Codex 的本机额度状态；不会重启 Codex 或中断任务。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var codexSettingsSection: some View {
        GroupBox("Codex") {
            VStack(alignment: .leading, spacing: 12) {
                codexConnection
                Divider()
                Toggle("在工作台显示 Codex", isOn: preferenceBinding(\.codexUsageEnabled))
                Toggle("显示 Codex 对话输入框", isOn: preferenceBinding(\.codexComposerEnabled))
                    .disabled(NexusEdition.current == .beta && !model.preferences.codexUsageEnabled)
                Text(NexusEdition.current == .beta && !model.preferences.codexUsageEnabled
                    ? "启用后，Nexus 会通过本机 Codex CLI 读取额度和模型列表。"
                    : "关闭输入框后，仍可从 Codex 的「对话记录」查看额度。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                WorkspaceDefaultModelPicker(
                    platform: "Codex",
                    selection: preferenceBinding(\.codexDefaultModel),
                    autoLoad: NexusEdition.current.allowsAutomaticDiscovery(isEnabled: model.preferences.codexUsageEnabled)
                ) {
                    try await CodexModelCatalog().fetch()
                }
                Divider()
                Text("Codex 工作目录")
                    .font(.subheadline.weight(.semibold))
                HStack {
                    Text(model.preferences.codexDefaultDirectoryURL.path)
                        .font(.caption)
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Spacer()
                    Button("更改…", action: onSelectCodexDefaultDirectory)
                    if model.preferences.codexDefaultDirectoryPath != nil {
                        Button("恢复默认") { updatePreferences { $0.codexDefaultDirectoryPath = nil } }
                    }
                }
                Text("新任务会自动使用此目录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private var workBuddySettingsSection: some View {
        GroupBox(PopupWorkspaceSettingsSection.workBuddy.rawValue) {
            VStack(alignment: .leading, spacing: 12) {
                workBuddyConnection
                Divider()
                Toggle("在工作台显示 CodeBuddy 对话", isOn: preferenceBinding(\.workBuddyStatusEnabled))
                if NexusEdition.current == .beta && !model.preferences.workBuddyStatusEnabled {
                    Text("启用后，Nexus 会检测本机 CodeBuddy CLI 并读取模型列表。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Divider()
                WorkspaceDefaultModelPicker(
                    platform: PopupWorkspaceSettingsSection.workBuddy.rawValue,
                    selection: preferenceBinding(\.workBuddyDefaultModel),
                    autoLoad: NexusEdition.current.allowsAutomaticDiscovery(isEnabled: model.preferences.workBuddyStatusEnabled)
                ) {
                    try await WorkBuddyModelCatalog().fetch()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private var tickTickSettingsSection: some View {
        GroupBox("滴答清单") {
            VStack(alignment: .leading, spacing: 12) {
                tickTickConnection
                Divider()
                Toggle("在工作台显示滴答任务", isOn: preferenceBinding(\.tickTickTasksEnabled))
                Picker("待办日期范围", selection: Binding(
                    get: { model.preferences.tickTickTaskRange },
                    set: { range in updatePreferences { $0.tickTickTaskRange = range } }
                )) {
                    ForEach(TickTickTaskRange.allCases, id: \.self) { range in
                        Text(range.title).tag(range)
                    }
                }
                .pickerStyle(.menu)
                .disabled(!model.preferences.tickTickTasksEnabled)
                Text("近几天从今天算起，按任务日期从近到远排列。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("显示逾期任务", isOn: preferenceBinding(\.tickTickIncludesOverdue))
                    .disabled(!model.preferences.tickTickTasksEnabled)
                Toggle("快速添加任务", isOn: preferenceBinding(\.quickAddEnabled))
                    .disabled(!model.preferences.tickTickTasksEnabled)
                    .opacity(model.preferences.tickTickTasksEnabled ? 1 : 0.55)
                if !model.preferences.tickTickTasksEnabled {
                    Text("启用滴答任务后会恢复此前的快速添加选择。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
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
            openService: { model.selectedSection = $0 }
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

    private var tickTickConnection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("滴答清单 Open API")
                        .font(.headline)
                    Text(model.tickTickConnectionState.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(model.tickTickConnectionState.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tickTickConnectionStatusColor)
            }
            HStack(spacing: 10) {
                Button("配置 Token 与默认清单", action: onConfigureTickTick)
                    .buttonStyle(.borderedProminent)
                Button("断开滴答清单", role: .destructive, action: onDisconnect)
                    .disabled(model.tickTickConnectionState == .unconfigured)
            }
            Text("Token 仅存于本机应用设置，不会访问钥匙串，也不会在这里显示。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var workBuddyConnection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("CodeBuddy 本机状态")
                        .font(.headline)
                    Text(model.workBuddyConnectionState.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(model.workBuddyConnectionState.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(workBuddyConnectionStatusColor)
            }
            Button("测试并刷新", action: onTestWorkBuddyConnection)
                .buttonStyle(.borderedProminent)
                .disabled(!canTestWorkBuddyConnection)
            Text("仅执行 codebuddy --version；不会读取积分、账号、Cookie 或登录态。")
                .font(.caption)
                .foregroundStyle(.secondary)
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

    private var canTestCodexConnection: Bool {
        guard model.preferences.codexUsageEnabled else { return false }
        if case .checking = model.codexConnectionState { return false }
        return true
    }

    private var canTestWorkBuddyConnection: Bool {
        if case .checking = model.workBuddyConnectionState { return false }
        return true
    }

    private var codexConnectionStatusColor: Color {
        switch model.codexConnectionState {
        case .connected:
            .green
        case .checking, .disabled:
            .secondary
        case .unavailable:
            .orange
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

    private var workBuddyConnectionStatusColor: Color {
        switch model.workBuddyConnectionState {
        case .available:
            .green
        case .unchecked, .checking:
            .secondary
        case .unavailable:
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
    @State private var search = ""
    let selected: PopupWorkspaceSettingsSection
    let onSelect: (PopupWorkspaceSettingsSection) -> Void

    var body: some View {
        let results = PopupWorkspaceSettingsSection.sections(matching: search)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("搜索设置", text: $search)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let first = results.first {
                            select(first)
                        }
                    }
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("清空搜索")
                }
            }
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .padding([.horizontal, .top], 12)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if results.isEmpty {
                            Text("未找到匹配的设置").font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(PopupWorkspaceSettingsSidebarGroup.allCases) { group in
                            let sections = results.filter { $0.sidebarGroup == group }
                            if !sections.isEmpty {
                                Text(group.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.top, group == results.first?.sidebarGroup ? 0 : 12)
                                    .padding(.bottom, 4)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(sections) { section in
                                    sectionButton(section).id(section)
                                }
                            }
                        }
                    }
                    .padding(12)
                }
                .onChange(of: selected) { section in
                    search = ""
                    proxy.scrollTo(section)
                }
                .onChange(of: search) { query in
                    if query.isEmpty { proxy.scrollTo(selected) }
                }
            }
        }
        .frame(width: 190)
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func select(_ section: PopupWorkspaceSettingsSection) {
        search = ""
        onSelect(section)
    }

    private func sectionButton(_ section: PopupWorkspaceSettingsSection) -> some View {
        Button {
            select(section)
        } label: {
            HStack(spacing: 10) {
                WorkspaceApplicationIconView(icon: section.sidebarIcon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.rawValue)
                    if let summary = section.sidebarSummary {
                        Text(summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                if selected == section {
                    RoundedRectangle(cornerRadius: 7).fill(accent.opacity(0.18))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == section ? .isSelected : [])
    }
}
