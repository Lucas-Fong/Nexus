import SwiftUI
import NotchUsageCore

struct QuickCaptureSettingsView: View {
    @ObservedObject var captureModel: QuickCaptureModel
    let onOpenService: (PopupWorkspaceSettingsSection) -> Void

    var body: some View {
        SettingsDetailSheet(title: "速记保存去向") {
            FeatureDestinationSection(title: "保存到", service: captureModel.destination.settings,
                                      openService: onOpenService) {
                Picker("保存到", selection: Binding<QuickCaptureDestination>(
                    get: { captureModel.destination },
                    set: { captureModel.setDestination($0) }
                )) {
                    ForEach(QuickCaptureDestination.allCases) { target in
                        Text(target.rawValue).tag(target)
                    }
                }
            } summary: {
                if captureModel.hasConfiguredDestination {
                    let target = captureModel.destinationSummary
                    Text(target)
                        .lineLimit(4)
                        .help(target)
                } else {
                    Text(missingTargetHint).foregroundStyle(.orange)
                }
            }
            if captureModel.destination == .obsidian && captureModel.hasConfiguredDestination {
                Text("每条速记单独保存为 Markdown 文件，图片保存在同级「附件」目录。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var missingTargetHint: String {
        switch captureModel.destination {
        case .flomo: "请先配置 Flomo 记录 API。"
        case .notion: "请先选择 Notion 速记数据库。"
        case .feishu: "请先设置飞书速记文件夹。"
        case .obsidian: QuickCaptureService.obsidianSetupMessage
        }
    }
}
