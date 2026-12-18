import SwiftUI
import NotchUsageCore

struct WorkspacePasteSettingsView: View {
    @Binding var routing: WorkspacePasteRouting
    let openSection: (PopupWorkspaceSettingsSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(WorkspacePasteRoute.tasks.title, isOn: $routing.tasks)
                        .toggleStyle(.switch)
                    Text("基础模型从文字中识别待办并添加到滴答清单。图片先在本机转为文字。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("设置基础模型") { openSection(.sharedModel) }
                        Button("设置滴答清单") { openSection(.tickTick) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(WorkspacePasteRoute.collection.title, isOn: $routing.collection)
                        .toggleStyle(.switch)
                    Text("普通网页按配置的去向保存。抖音视频由「网页收藏」里的抖音转录处理。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("设置网页收藏") { openSection(.collection) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
    }
}
