import SwiftUI
import NotchUsageCore

struct QuickCaptureSettingsView: View {
    let targets: [QuickCaptureDestination: String]
    let shortcut: NotionMeetingNotesShortcut
    let onChangeShortcut: (NotionMeetingNotesShortcut) -> Bool
    let onOpenService: (PopupWorkspaceSettingsSection) -> Void
    let onOpenQuickCapture: () -> Void

    @AppStorage(QuickCaptureDestination.preferenceKey) private var destination: QuickCaptureDestination = .flomo
    @State private var shortcutConflict = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox("保存去向") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("打开时保存到", selection: $destination) {
                        ForEach(QuickCaptureDestination.allCases) { target in
                            Text(target.rawValue).tag(target)
                        }
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        Text(targets[destination] ?? "尚未配置保存去向")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Spacer()
                        Button("配置 \(destination.rawValue)") { onOpenService(destination.settings) }
                    }
                    Text("在工作台的速记切换去向时，这里会同步更新。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }

            GroupBox("全局快捷键") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        MeetingNotesShortcutRecorder(label: "速记", shortcut: shortcut, onShortcutCaptured: updateShortcut)
                            .frame(width: 210, height: 30)
                        Button("恢复默认") { updateShortcut(.quickCaptureDefault) }
                    }
                    Text(shortcutConflict
                         ? "这个组合键无法注册，可能已被占用。请试试其他组合。"
                         : "点击快捷键框后，按下要使用的组合键。")
                        .font(.caption)
                        .foregroundStyle(shortcutConflict ? Color.orange : Color.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            Button("打开速记", action: onOpenQuickCapture)
                .buttonStyle(.borderedProminent)
        }
    }

    private func updateShortcut(_ candidate: NotionMeetingNotesShortcut) {
        shortcutConflict = !onChangeShortcut(candidate)
    }
}
