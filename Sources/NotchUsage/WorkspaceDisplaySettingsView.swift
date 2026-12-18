import NotchUsageCore
import SwiftUI

struct WorkspaceDisplaySettingsView: View {
    @Binding var preferences: PopupWorkspacePreferences
    @State private var editingOrder: WorkspaceOrderGroup?
    @State private var showsMenuHelp = false

    private var entryDetail: String {
        switch preferences.workspaceEntryMode {
        case .automatic: "悬停在刘海处打开，无刘海时显示悬浮球。"
        case .floatingBall: "悬停在悬浮球上打开工作台。"
        case .disabled: "已关闭悬停入口，保留位置和排序。"
        }
    }

    private var anchor: Binding<FloatingBallAnchor?> {
        Binding(
            get: { FloatingBallAnchor.allCases.first { $0.position == preferences.floatingBallPosition } },
            set: { if let anchor = $0 { preferences.floatingBallPosition = anchor.position } }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsPrimaryControl(title: "工作台入口", detail: entryDetail) {
                Picker("弹出方式", selection: $preferences.workspaceEntryMode) {
                    ForEach(WorkspaceEntryMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden().pickerStyle(.segmented)
            }

            SettingsListGroup(title: "显示选项") {
                if preferences.workspaceEntryMode != .disabled {
                    SettingsControlRow(symbol: "arrow.up.and.down.and.arrow.left.and.right", title: "悬浮球位置",
                                       detail: "可拖动到屏幕边缘，保留部分球体") {
                        Picker("悬浮球位置", selection: anchor) {
                            if anchor.wrappedValue == nil {
                                Text("自定义").tag(nil as FloatingBallAnchor?)
                            }
                            ForEach(FloatingBallAnchor.allCases, id: \.self) { anchor in
                                Text(anchor.title).tag(Optional(anchor))
                            }
                        }
                        .labelsHidden().pickerStyle(.menu)
                    }
                    SettingsRowDivider()
                }
                SettingsControlRow(symbol: "menubar.rectangle", title: "菜单栏图标",
                                   detail: "在菜单栏显示 Nexus 仪表盘",
                                   active: preferences.menuBarIconEnabled) {
                    Button {
                        showsMenuHelp = true
                    } label: {
                        Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("找不到菜单栏图标？")
                    .accessibilityLabel("菜单栏图标显示帮助")
                    .popover(isPresented: $showsMenuHelp) {
                        Text("请在「系统设置 → 菜单栏 → 允许在菜单栏显示」中开启 \(NexusEdition.current.displayName)。旧版名称可能显示为 Codex Notch。菜单栏空间不足时，系统也可能隐藏图标。")
                            .font(.callout).frame(width: 250).padding(14)
                    }
                    Toggle("在菜单栏显示仪表盘图标", isOn: $preferences.menuBarIconEnabled)
                        .labelsHidden().toggleStyle(.switch)
                }
            }

            SettingsListGroup(title: "排列顺序") {
                let sections = preferences.workspaceCardSections
                SettingsDetailRow(symbol: "rectangle.3.group", title: WorkspaceOrderGroup.sections.rawValue,
                                  detail: sections.map(\.title).joined(separator: "、"),
                                  status: "\(sections.count) 个区块") { editingOrder = .sections }
                SettingsRowDivider()
                let visible = preferences.visibleConversationSources
                SettingsDetailRow(symbol: "bubble.left.and.bubble.right", title: WorkspaceOrderGroup.conversations.rawValue,
                                  detail: visible.isEmpty ? "尚未开启 AI 对话" : visible.map(\.settingsSection.rawValue).joined(separator: "、"),
                                  status: "\(visible.count) / \(PopupWorkspacePreferences.visibleConversationLimit) 个 AI",
                                  active: !visible.isEmpty) { editingOrder = .conversations }
            }
        }
        .sheet(item: $editingOrder) { group in
            SettingsDetailSheet(title: group.rawValue) {
                WorkspaceApplicationOrderView(group: group, preferences: preferences) { change in
                    change(&preferences)
                }
            }
        }
    }
}
