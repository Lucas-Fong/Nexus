import SwiftUI
import NotchUsageCore

struct QuickCaptureSettingsView: View {
    @ObservedObject var captureModel: QuickCaptureModel
    let onOpenService: (PopupWorkspaceSettingsSection) -> Void

    var body: some View {
        SettingsDetailSheet(title: "速记保存去向") {
            Picker("保存到", selection: Binding<QuickCaptureDestination>(
                get: { captureModel.destination },
                set: { captureModel.setDestination($0) }
            )) {
                ForEach(QuickCaptureDestination.allCases) { target in
                    Text(target.rawValue).tag(target)
                }
            }
            .pickerStyle(.segmented)
            let target = captureModel.destinationSummary
            Text(target)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .help(target)
            if captureModel.destination == .obsidian && captureModel.hasConfiguredDestination {
                Text("每条速记单独保存为 Markdown 文件，图片保存在同级「附件」目录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("配置 \(captureModel.destination.rawValue)") {
                onOpenService(captureModel.destination.settings)
            }
            .fixedSize()
        }
    }
}
