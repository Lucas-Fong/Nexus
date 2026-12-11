import SwiftUI
import NotchUsageCore

struct QuickCaptureSettingsView: View {
    @ObservedObject var captureModel: QuickCaptureModel
    let shortcut: NotionMeetingNotesShortcut
    @Binding var saveShortcut: NotionMeetingNotesShortcut
    let onChangeShortcut: (NotionMeetingNotesShortcut) -> Bool
    let onOpenService: (PopupWorkspaceSettingsSection) -> Void
    let onOpenQuickCapture: () -> Void

    @State private var shortcutError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox("保存去向") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("保存到", selection: Binding<QuickCaptureDestination>(
                        get: { captureModel.destination },
                        set: { captureModel.setDestination($0) }
                    )) {
                        ForEach(QuickCaptureDestination.allCases) { target in
                            Text(target.rawValue).tag(target)
                        }
                    }
                    .pickerStyle(.segmented)
                    HStack {
                        Text(captureModel.targets[captureModel.destination] ?? "尚未配置保存去向")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Spacer()
                        Button("配置 \(captureModel.destination.rawValue)") {
                            onOpenService(captureModel.destination.settings)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }

            GroupBox("快捷键") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("打开速记").frame(width: 58, alignment: .leading)
                        MeetingNotesShortcutRecorder(label: "打开速记", shortcut: shortcut, onShortcutCaptured: updateShortcut)
                            .frame(width: 210, height: 30)
                        Button("恢复默认") { updateShortcut(.quickCaptureDefault) }
                            .accessibilityLabel("恢复默认打开快捷键")
                    }
                    HStack(spacing: 10) {
                        Text("保存速记").frame(width: 58, alignment: .leading)
                        MeetingNotesShortcutRecorder(label: "保存速记", shortcut: saveShortcut, onShortcutCaptured: updateSaveShortcut)
                            .frame(width: 210, height: 30)
                        Button("恢复默认") { updateSaveShortcut(.quickCaptureSaveDefault) }
                            .accessibilityLabel("恢复默认保存快捷键")
                    }
                    Text(shortcutError ?? "打开快捷键全局生效，保存快捷键在速记正文聚焦时生效。")
                        .font(.caption)
                        .foregroundStyle(shortcutError == nil ? Color.secondary : Color.orange)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            Button("打开速记", action: onOpenQuickCapture)
                .buttonStyle(.borderedProminent)
        }
        .onAppear(perform: captureModel.refreshTargets)
    }

    private func updateShortcut(_ candidate: NotionMeetingNotesShortcut) {
        guard !saveShortcut.matchesKeyPress(keyCode: candidate.keyCode, modifiers: candidate.modifiers) else {
            shortcutError = "打开和保存速记请使用不同的快捷键。"
            return
        }
        shortcutError = onChangeShortcut(candidate) ? nil : "这个组合键无法注册，可能已被占用。"
    }

    private func updateSaveShortcut(_ candidate: NotionMeetingNotesShortcut) {
        guard !candidate.matchesKeyPress(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) else {
            shortcutError = "打开和保存速记请使用不同的快捷键。"
            return
        }
        saveShortcut = candidate
        shortcutError = nil
    }
}
