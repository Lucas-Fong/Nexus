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
        onChatModelConfigurationChanged: @escaping () -> Void,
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
        onDownloadErrorLog: @escaping () -> Void,
        onQuit: @escaping () -> Void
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
            onChatModelConfigurationChanged: onChatModelConfigurationChanged,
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
            onDownloadErrorLog: onDownloadErrorLog,
            onQuit: onQuit
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "配置弹出工作台"
        window.minSize = NSSize(width: 700, height: 500)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        super.init(window: window)
        WorkspaceAppearanceApplier.apply(initialPreferences.appearance, to: window)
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
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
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
    let onChatModelConfigurationChanged: () -> Void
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
    let onDownloadErrorLog: () -> Void
    let onQuit: () -> Void

    private var paletteColors: WorkspacePaletteColors? {
        model.preferences.palette.colors(for: colorScheme)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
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
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                }
                .id(model.selectedSection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Spacer()
                Button("退出 Nexus", role: .destructive, action: onQuit)
                    .buttonStyle(.bordered)
            }
            .padding(16)
        }
        .frame(minWidth: 700, minHeight: 500)
        .background(paletteColors?.surface ?? .clear)
        .workspacePalette(paletteColors)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(PopupWorkspaceSettingsSidebarGroup.allCases) { group in
                    Text(group.rawValue)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.top, group == .common ? 0 : 12)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(PopupWorkspaceSettingsSection.sections(in: group)) { section in
                        sectionButton(section)
                    }
                }
            }
            .padding(12)
        }
        .frame(width: 190)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(paletteColors?.sidebar ?? Color(nsColor: .controlBackgroundColor))
    }

    private func sectionButton(_ section: PopupWorkspaceSettingsSection) -> some View {
        Button {
            model.selectedSection = section
        } label: {
            HStack(spacing: 10) {
                WorkspaceApplicationIconView(icon: section.sidebarIcon)
                Text(section.rawValue)
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background {
                    if model.selectedSection == section {
                        RoundedRectangle(cornerRadius: 7)
                            .fill((paletteColors?.accent ?? .accentColor).opacity(0.18))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.selectedSection == section ? .isSelected : [])
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch model.selectedSection {
        case .display:
            displaySection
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
        case .chatModel:
            ChatModelSettingsView(
                showsComposer: preferenceBinding(\.chatModelComposerEnabled),
                onConfigurationChanged: onChatModelConfigurationChanged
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
                provider: preferenceBinding(\.calendarProvider),
                enabled: preferenceBinding(\.calendarEnabled),
                localSourceIDs: Binding(
                    get: { model.preferences.localCalendarSourceIDs },
                    set: { sourceIDs in
                        updatePreferences {
                            $0.localCalendarSourceIDs = sourceIDs
                            if !sourceIDs.isEmpty { $0.calendarEnabled = true }
                        }
                    }
                ),
                weComSourceID: calendarSourceBinding(\.weComCalendarSourceID),
                weComCLISourceID: calendarSourceBinding(\.weComCLICalendarSourceID),
                openPermissions: { model.selectedSection = .permissions }
            )
        case .paste:
            WorkspacePasteSettingsView(
                routing: preferenceBinding(\.pasteRouting),
                openSection: { model.selectedSection = $0 }
            )
        case .collection:
            collectionSettingsSection
        case .notes:
            let feishu = try? feishuConfigurationStore.load()
            WorkspaceNotesSettingsView(
                notesProvider: preferenceBinding(\.notesProvider),
                shortcuts: .init(meetingRecord: model.preferences.notionMeetingNotesShortcut, note: model.preferences.notionNoteShortcut),
                obsidian: try? obsidianStore.load(),
                openObsidian: { model.selectedSection = .obsidian },
                hasFeishuNoteFolders: feishu?.noteDocumentsEnabled == true && feishu?.meetingNotesEnabled == true,
                onMeetingShortcutChanged: onMeetingNotesShortcutChanged,
                onNoteShortcutChanged: onNoteShortcutChanged
            )
        case .quickCapture:
            QuickCaptureSettingsView(
                captureModel: quickCaptureModel,
                saveShortcut: preferenceBinding(\.quickCaptureSaveShortcut),
                onOpenService: { model.selectedSection = $0 }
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
                store: obsidianStore, onConfigurationChanged: onObsidianConfigurationChanged,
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
            appearanceSection
        case .support:
            supportSection
        }
    }

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 18) {
            GroupBox("工作台入口") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("弹出方式", selection: preferenceBinding(\.workspaceEntryMode)) {
                        ForEach(WorkspaceEntryMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    if model.preferences.workspaceEntryMode == .automatic {
                        Text("有刘海时悬停打开工作台，无刘海时显示悬浮球。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if model.preferences.workspaceEntryMode != .disabled {
                        Picker("悬浮球位置", selection: floatingBallAnchorBinding) {
                            if floatingBallAnchorBinding.wrappedValue == nil {
                                Text("自定义").tag(nil as FloatingBallAnchor?)
                            }
                            ForEach(FloatingBallAnchor.allCases, id: \.self) { anchor in
                                Text(anchor.title).tag(Optional(anchor))
                            }
                        }
                        .pickerStyle(.menu)
                        Text("悬停打开工作台。拖到屏幕边缘时会保留部分球体。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            GroupBox("菜单栏") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("在菜单栏显示仪表盘图标", isOn: preferenceBinding(\.menuBarIconEnabled))
                    Text("若图标未显示，请在 macOS“系统设置 → 菜单栏 → 允许在菜单栏显示”中开启 Codex Notch（Nexus 原名称）；空间不足时系统也可能隐藏图标。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            WorkspaceApplicationOrderView(
                preferences: model.preferences,
                onUpdate: { change in updatePreferences(change) }
            )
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
                Text("关闭输入框后，仍可从 Codex 的「对话记录」查看额度。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                WorkspaceDefaultModelPicker(platform: "Codex", selection: preferenceBinding(\.codexDefaultModel)) {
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
                Divider()
                WorkspaceDefaultModelPicker(
                    platform: PopupWorkspaceSettingsSection.workBuddy.rawValue,
                    selection: preferenceBinding(\.workBuddyDefaultModel)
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

    @ViewBuilder
    private var collectionSettingsSection: some View {
        WebCollectionSettingsView(
            isEnabled: preferenceBinding(\.webCollectionEnabled),
            destinationStore: collectionDestinationStore,
            obsidianStore: obsidianStore,
            openObsidian: { model.selectedSection = .obsidian },
            douyinSettings: DouyinCollectionSettingsView(
                enabled: preferenceBinding(\.pasteRouting.douyin),
                defaultMode: preferenceBinding(\.douyinSpeechMode)
            )
        )
        PicGoCollectionSettingsView(store: picGoCollectionConfigurationStore)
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

    @ViewBuilder
    private var appearanceSection: some View {
        GroupBox("明暗模式") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("明暗模式", selection: appearanceBinding) {
                    Text("跟随电脑").tag(WorkspaceAppearance.system)
                    Text("深色").tag(WorkspaceAppearance.dark)
                    Text("浅色").tag(WorkspaceAppearance.light)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        GroupBox("配色") {
            HStack(spacing: 8) {
                ForEach(WorkspacePalette.allCases, id: \.self) { palette in
                    paletteButton(palette)
                }
            }
            .padding(.vertical, 4)
        }
        GroupBox("工作台字号") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(WorkspaceFontApplication.allCases) { application in
                    let title = application.settingsSection.rawValue
                    HStack {
                        Text(application == .cubox ? "\(title) 收藏状态" : title)
                        Spacer()
                        Picker("\(title) 字号", selection: fontSizeBinding(for: application)) {
                            ForEach(WorkspaceFontSize.allCases, id: \.self) { size in
                                Text(size.title).tag(size)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 192)
                        .accessibilityIdentifier("nexus-font-size-\(application.rawValue)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private func paletteButton(_ palette: WorkspacePalette) -> some View {
        let colors = palette.colors(for: colorScheme)
        let accent = colors?.accent ?? .accentColor
        let isSelected = palette == model.preferences.palette
        let shape = RoundedRectangle(cornerRadius: 8)
        return Button {
            if !isSelected { updatePreferences { $0.palette = palette } }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Circle()
                        .fill(accent)
                        .frame(width: 12, height: 12)
                    Spacer(minLength: 4)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                    }
                }
                Text(palette.title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colors?.sidebar ?? Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay {
                shape.strokeBorder(isSelected ? accent : Color.primary.opacity(0.15), lineWidth: isSelected ? 1.5 : 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(palette.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("nexus-palette-\(palette.rawValue)")
    }

    private func fontSizeBinding(for application: WorkspaceFontApplication) -> Binding<WorkspaceFontSize> {
        Binding(
            get: { model.preferences.fontSize(for: application) },
            set: { size in updatePreferences { $0.setFontSize(size, for: application) } }
        )
    }

    private var supportSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            NexusUpdateSettingsView()
            GroupBox("错误日志") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("导出当前运行期间最近 100 条已分类错误，便于排查收藏、图床、Notion 与 Codex 派发问题。")
                        .font(.body)
                    Text("日志不包含 Token、Cookie、网页正文、完整链接或系统原始日志；不会自动上传。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("下载错误日志…", action: onDownloadErrorLog)
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
    }

    private var appearanceBinding: Binding<WorkspaceAppearance> {
        Binding(
            get: { model.preferences.appearance },
            set: { appearance in updatePreferences { $0.appearance = appearance } }
        )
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

    private var floatingBallAnchorBinding: Binding<FloatingBallAnchor?> {
        Binding(
            get: {
                FloatingBallAnchor.allCases.first { $0.position == model.preferences.floatingBallPosition }
            },
            set: { anchor in
                guard let anchor else { return }
                updatePreferences { $0.floatingBallPosition = anchor.position }
            }
        )
    }

    private func preferenceBinding<Value>(
        _ keyPath: WritableKeyPath<PopupWorkspacePreferences, Value>
    ) -> Binding<Value> {
        Binding(
            get: { model.preferences[keyPath: keyPath] },
            set: { value in updatePreferences { $0[keyPath: keyPath] = value } }
        )
    }

    private func calendarSourceBinding(_ keyPath: WritableKeyPath<PopupWorkspacePreferences, String?>) -> Binding<String?> {
        Binding(
            get: { model.preferences[keyPath: keyPath] },
            set: { sourceID in
                updatePreferences {
                    $0[keyPath: keyPath] = sourceID
                    if sourceID != nil { $0.calendarEnabled = true }
                }
            }
        )
    }

    private func updatePreferences(_ mutate: (inout PopupWorkspacePreferences) -> Void) {
        var preferences = model.preferences
        mutate(&preferences)
        model.preferences = preferences
        onPreferencesChanged(preferences)
    }
}
