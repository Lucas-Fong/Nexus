import NotchUsageCore
import SwiftUI

struct CodexSettingsView: View {
    @Binding var preferences: PopupWorkspacePreferences
    let connection: CodexConnectionState
    let testConnection: () -> Void
    let selectDirectory: () -> Void
    @State private var showsDirectory = false

    private var displayDetail: String? {
        guard !preferences.codexUsageEnabled else { return nil }
        if NexusEdition.current == .beta {
            return "已保留设置。启用后将通过本机 Codex CLI 读取额度和模型列表。"
        }
        return "Codex 已隐藏，保留输入框、模型和工作目录设置。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsPrimaryControl(title: "在工作台显示 Codex", detail: displayDetail) {
                Toggle("在工作台显示 Codex", isOn: $preferences.codexUsageEnabled)
                    .labelsHidden().toggleStyle(.switch)
                    .accessibilityHint("关闭后保留输入框、模型和工作目录设置")
            }

            SettingsListGroup(title: "本地连接") {
                connectionRow
            }

            SettingsListGroup(title: "对话与任务") {
                SettingsControlRow(
                    symbol: "text.bubble", title: "对话输入框",
                    detail: preferences.codexComposerSummary,
                    active: preferences.codexComposerEnabled
                ) {
                    Toggle("显示 Codex 对话输入框", isOn: $preferences.codexComposerEnabled)
                        .labelsHidden().toggleStyle(.switch)
                        .disabled(NexusEdition.current == .beta && !preferences.codexUsageEnabled)
                        .accessibilityHint(preferences.codexComposerSummary)
                }
                SettingsRowDivider()
                WorkspaceDefaultModelPicker(
                    platform: "Codex",
                    selection: $preferences.codexDefaultModel,
                    autoLoad: NexusEdition.current.allowsAutomaticDiscovery(isEnabled: preferences.codexUsageEnabled),
                    showsSettingsRow: true
                ) {
                    try await CodexModelCatalog().fetch()
                }
                SettingsRowDivider()
                SettingsDetailRow(
                    symbol: "folder", title: "工作目录",
                    detail: preferences.codexDefaultDirectoryURL.path,
                    status: preferences.codexDefaultDirectoryPath == nil ? "默认" : "自定义"
                ) { showsDirectory = true }
                .truncationMode(.middle)
            }
        }
        .sheet(isPresented: $showsDirectory) {
            SettingsDetailSheet(title: "工作目录") {
                Text("新建 Codex 任务时会自动使用此目录。")
                    .font(.callout).foregroundStyle(.secondary)
                ViewThatFits(in: .vertical) {
                    directoryPath
                    ScrollView { directoryPath }
                }
                .frame(maxHeight: 144)
                HStack {
                    Button("更改…", action: selectDirectory)
                        .accessibilityLabel("更改 Codex 工作目录")
                    if preferences.codexDefaultDirectoryPath != nil {
                        Button("恢复默认") { preferences.codexDefaultDirectoryPath = nil }
                            .accessibilityLabel("恢复 Codex 默认工作目录")
                    }
                }
            }
            .onExitCommand { showsDirectory = false }
        }
    }

    private var directoryPath: some View {
        Text(preferences.codexDefaultDirectoryURL.path)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var connectionRow: some View {
        HStack(spacing: 12) {
            connectionIcon
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(connection.title).fontWeight(.medium)
                Text(connection.detail)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button("测试并刷新", action: testConnection)
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .disabled(!preferences.codexUsageEnabled || !connection.canTest)
                .accessibilityLabel("测试并刷新 Codex 本地连接")
                .help("仅读取本机额度，不会重启 Codex 或中断任务。")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var connectionIcon: some View {
        switch connection {
        case .disabled:
            SettingsRowIcon(symbol: "minus.circle", active: false)
        case .checking:
            ProgressView().controlSize(.small)
        case .connected:
            Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
        case .unavailable:
            Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.orange)
        }
    }
}
