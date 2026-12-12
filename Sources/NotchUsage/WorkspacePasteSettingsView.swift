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
                    Text("识别文本或图片中的待办，添加到滴答清单。图片先在本机识别文字。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("设置对话模型") { openSection(.chatModel) }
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
                    Text("将公开网页链接保存到网页收藏中选定的去向。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("设置收藏去向") { openSection(.collection) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(WorkspacePasteRoute.douyin.title, isOn: $routing.douyin)
                        .toggleStyle(.switch)
                    Text("识别抖音视频链接或分享文字，提取原文和关键截图。预览后可保存到 Notion「收藏笔记」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("设置 Notion") { openSection(.notion) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
    }
}
