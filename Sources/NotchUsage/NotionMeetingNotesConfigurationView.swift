import AppKit
import Carbon.HIToolbox
import SwiftUI
import NotchUsageCore

/// Configuration for the separate Meeting Notes workflow. Authorization and database discovery
/// happen only when the user presses the explicit button below; no page is created from here.
struct NotionMeetingNotesConfigurationView: View {
    let store: any NotionMeetingNotesConfigurationStoring
    let authorizer: any NotionCLIAuthorizing
    let databaseDiscoverer: any NotionMeetingNotesDatabaseDiscovering
    let onMeetingShortcutChanged: (NotionMeetingNotesShortcut) -> Bool
    let onNoteShortcutChanged: (NotionMeetingNotesShortcut) -> Bool
    let onConfigurationChanged: () -> Void

    @State private var accessToken: String
    @State private var databases: [NotionMeetingNotesDatabaseChoice]
    @State private var selectedDataSourceID: String
    @State private var statusMessage = ""
    @State private var isReadingDatabases = false
    @State private var shortcuts: NotionQuickActionShortcuts

    init(
        store: any NotionMeetingNotesConfigurationStoring,
        authorizer: any NotionCLIAuthorizing = NotionCLIAuthorizer(),
        databaseDiscoverer: any NotionMeetingNotesDatabaseDiscovering = NotionMeetingNotesDatabaseDiscoverer(),
        meetingShortcut: NotionMeetingNotesShortcut = .default,
        noteShortcut: NotionMeetingNotesShortcut = .noteDefault,
        onMeetingShortcutChanged: @escaping (NotionMeetingNotesShortcut) -> Bool = { _ in true },
        onNoteShortcutChanged: @escaping (NotionMeetingNotesShortcut) -> Bool = { _ in true },
        onConfigurationChanged: @escaping () -> Void = {}
    ) {
        self.store = store
        self.authorizer = authorizer
        self.databaseDiscoverer = databaseDiscoverer
        self.onMeetingShortcutChanged = onMeetingShortcutChanged
        self.onNoteShortcutChanged = onNoteShortcutChanged
        self.onConfigurationChanged = onConfigurationChanged
        let configuration = (try? store.load()) ?? .init()
        _accessToken = State(initialValue: configuration.token)
        _selectedDataSourceID = State(initialValue: configuration.dataSourceID)
        _databases = State(initialValue: configuration.dataSourceID.isEmpty ? [] : [
            .init(
                dataSourceID: configuration.dataSourceID,
                title: configuration.dataSourceTitle,
                titleProperty: configuration.titleProperty
            )
        ])
        _shortcuts = State(initialValue: .init(
            meetingRecord: meetingShortcut,
            note: noteShortcut
        ))
    }

    var body: some View {
        GroupBox("Notion AI Meeting Notes") {
            VStack(alignment: .leading, spacing: 12) {
                Text("选择一个 Notion 数据库。Nexus 可用下方两个全局快捷键或菜单栏，分别创建“会议记录 @Now”与“New task”模板的新页面。")
                    .font(.body)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("全局快捷键")
                        .font(.headline)
                    HStack(spacing: 10) {
                        Text("创建会议纪要")
                            .frame(width: 94, alignment: .leading)
                        MeetingNotesShortcutRecorder(
                            shortcut: shortcuts.meetingRecord,
                            onShortcutCaptured: applyMeetingShortcut
                        )
                            .frame(width: 210, height: 30)
                            .id(NotionQuickActionShortcutTarget.meetingRecord)
                        Button("恢复默认") { applyMeetingShortcut(.default) }
                            .buttonStyle(.bordered)
                    }
                    HStack(spacing: 10) {
                        Text("新建 Notion 笔记")
                            .frame(width: 94, alignment: .leading)
                        MeetingNotesShortcutRecorder(
                            shortcut: shortcuts.note,
                            onShortcutCaptured: applyNoteShortcut
                        )
                            .frame(width: 210, height: 30)
                            .id(NotionQuickActionShortcutTarget.note)
                        Button("恢复默认") { applyNoteShortcut(.noteDefault) }
                            .buttonStyle(.bordered)
                    }
                    Text("点击快捷键框后，按包含 Control、Option 或 Command 的组合会立即生效。会议纪要默认 Control + F1；笔记默认 Control + Option + N。若与 macOS 或其它应用冲突，将保持原快捷键，菜单入口不受影响。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("Notion 数据库", selection: $selectedDataSourceID) {
                    Text("请选择数据库").tag("")
                    ForEach(databases) { database in
                        Text(database.title).tag(database.dataSourceID)
                    }
                }
                .pickerStyle(.menu)
                .disabled(isReadingDatabases)

                HStack(spacing: 10) {
                    Button(readButtonTitle) { readDatabases() }
                        .buttonStyle(.bordered)
                        .disabled(isReadingDatabases)
                    Button("保存") { save() }
                        .buttonStyle(.borderedProminent)
                        .disabled(isReadingDatabases || selectedDatabase == nil || accessToken.isEmpty)
                    Button("清除", role: .destructive) { clear() }
                        .disabled(isReadingDatabases || (!hasSavedConfiguration && selectedDataSourceID.isEmpty))
                }

                if isReadingDatabases {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(accessToken.isEmpty ? "正在授权并读取数据库…" : "正在读取数据库…")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("一次性设置：请确认该数据库已共享给 Nexus，并保留“会议记录 @Now”和“New task”两个模板。会议记录模板应包含 /meet（AI Meeting Notes）；Nexus 不保存音频，也不会代替你确认“开始转写”。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private var selectedDatabase: NotionMeetingNotesDatabaseChoice? {
        databases.first(where: { $0.dataSourceID == selectedDataSourceID })
    }

    private var hasSavedConfiguration: Bool {
        (try? store.load().isPersistable) ?? false
    }

    private var readButtonTitle: String {
        accessToken.isEmpty ? "授权并读取数据库" : "刷新数据库"
    }

    private func readDatabases() {
        isReadingDatabases = true
        statusMessage = ""
        let currentToken = accessToken
        Task {
            do {
                let token = currentToken.isEmpty ? try await authorizer.authorize() : currentToken
                let discovered = try await databaseDiscoverer.discover(accessToken: token)
                accessToken = token
                databases = discovered
                if !discovered.contains(where: { $0.dataSourceID == selectedDataSourceID }) {
                    selectedDataSourceID = discovered.first?.dataSourceID ?? ""
                }
                statusMessage = discovered.isEmpty
                    ? "未找到可写入的 Notion 数据库；请确认已在 Notion 中共享该数据库。"
                    : "已读取 \(discovered.count) 个可用数据库，请选择后保存。"
            } catch {
                // A stored token can expire or lose access. Do not keep presenting it as a
                // reusable authorization; the next explicit button press must reauthorize.
                if !currentToken.isEmpty {
                    accessToken = ""
                }
                statusMessage = currentToken.isEmpty
                    ? "Notion 授权或数据库读取失败，请完成授权后重试。"
                    : "无法读取数据库，请重新授权后重试。"
            }
            isReadingDatabases = false
        }
    }

    private func save() {
        guard let database = selectedDatabase,
              !accessToken.isEmpty else {
            statusMessage = "请先授权并选择一个 Notion 数据库。"
            return
        }
        do {
            try store.save(.init(
                token: accessToken,
                dataSourceID: database.dataSourceID,
                dataSourceTitle: database.title,
                titleProperty: database.titleProperty
            ))
            onConfigurationChanged()
            statusMessage = "已保存。可使用 \(shortcuts.meetingRecord.displayName) 创建会议纪要，或使用 \(shortcuts.note.displayName) 新建 Notion 笔记。"
        } catch {
            statusMessage = "暂时无法保存会议纪要配置，请稍后重试。"
        }
    }

    private func clear() {
        do {
            try store.clear()
            accessToken = ""
            databases = []
            selectedDataSourceID = ""
            statusMessage = "已清除会议纪要授权与数据库设置；两个全局快捷键保持不变。"
            onConfigurationChanged()
        } catch {
            statusMessage = "暂时无法清除设置，请稍后重试。"
        }
    }

    private func applyMeetingShortcut(_ candidate: NotionMeetingNotesShortcut) {
        applyShortcut(candidate, for: .meetingRecord)
    }

    private func applyNoteShortcut(_ candidate: NotionMeetingNotesShortcut) {
        applyShortcut(candidate, for: .note)
    }

    private func applyShortcut(
        _ candidate: NotionMeetingNotesShortcut,
        for target: NotionQuickActionShortcutTarget
    ) {
        guard candidate.isValid else {
            statusMessage = "快捷键必须包含 Control、Option 或 Command。"
            return
        }
        let onChanged = switch target {
        case .meetingRecord: onMeetingShortcutChanged
        case .note: onNoteShortcutChanged
        }
        guard onChanged(candidate) else {
            statusMessage = "无法注册 \(candidate.displayName)，可能已被 macOS 或其它应用占用；原快捷键保持不变。"
            return
        }
        shortcuts.update(candidate, for: target)
        let actionName = switch target {
        case .meetingRecord: "会议纪要"
        case .note: "Notion 笔记"
        }
        statusMessage = "已保存\(actionName)全局快捷键：\(candidate.displayName)。"
    }
}

private struct MeetingNotesShortcutRecorder: NSViewRepresentable {
    let shortcut: NotionMeetingNotesShortcut
    let onShortcutCaptured: (NotionMeetingNotesShortcut) -> Void

    func makeNSView(context: Context) -> MeetingNotesShortcutRecorderControl {
        let control = MeetingNotesShortcutRecorderControl()
        control.displayedShortcut = shortcut
        bindCallback(to: control)
        return control
    }

    func updateNSView(_ nsView: MeetingNotesShortcutRecorderControl, context: Context) {
        nsView.displayedShortcut = shortcut
        bindCallback(to: nsView)
    }

    private func bindCallback(to control: MeetingNotesShortcutRecorderControl) {
        control.onShortcutCaptured = { candidate in
            DispatchQueue.main.async {
                onShortcutCaptured(candidate)
            }
        }
    }
}

private final class MeetingNotesShortcutRecorderControl: NSTextField {
    var onShortcutCaptured: ((NotionMeetingNotesShortcut) -> Void)?
    var displayedShortcut: NotionMeetingNotesShortcut = .default {
        didSet { stringValue = displayedShortcut.displayName }
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEditable = false
        isSelectable = false
        isBezeled = true
        focusRingType = .default
        alignment = .left
        lineBreakMode = .byTruncatingTail
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func mouseDown(with event: NSEvent) {
        guard window?.makeFirstResponder(self) == true else {
            NSSound.beep()
            return
        }
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        capture(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        capture(event)
        return true
    }

    private func capture(_ event: NSEvent) {
        var modifiers: UInt32 = 0
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }

        let candidate = NotionMeetingNotesShortcut(
            keyCode: UInt32(event.keyCode),
            modifiers: modifiers
        )
        guard candidate.isValid else {
            NSSound.beep()
            return
        }
        onShortcutCaptured?(candidate)
    }
}
