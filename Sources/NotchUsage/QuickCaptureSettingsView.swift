import SwiftUI
import NotchUsageCore

struct QuickCaptureSettingsView: View {
    @ObservedObject var captureModel: QuickCaptureModel
    @Binding var saveShortcut: NotionMeetingNotesShortcut
    let onOpenService: (PopupWorkspaceSettingsSection) -> Void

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
                        Text("保存速记").frame(width: 58, alignment: .leading)
                        MeetingNotesShortcutRecorder(label: "保存速记", shortcut: saveShortcut, onShortcutCaptured: { saveShortcut = $0 })
                            .frame(width: 210, height: 30)
                        Button("恢复默认") { saveShortcut = .quickCaptureSaveDefault }
                            .accessibilityLabel("恢复默认保存快捷键")
                    }
                    Text("保存快捷键在速记正文聚焦时生效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
        .onAppear(perform: captureModel.refreshTargets)
    }
}
