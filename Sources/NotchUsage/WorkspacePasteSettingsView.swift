import SwiftUI
import NotchUsageCore

struct WorkspacePasteSettingsView: View {
    @Binding var routing: WorkspacePasteRouting
    let webCollectionEnabled: Bool
    let openSection: (PopupWorkspaceSettingsSection) -> Void

    var body: some View {
        SettingsListGroup(title: "粘贴内容的处理方式") {
            routeRow(.tasks, symbol: "checklist", isOn: $routing.tasks,
                     detail: "基础模型从文字中识别待办并添加到滴答清单。图片先在本机转为文字。") {
                Button("设置基础模型") { openSection(.sharedModel) }
                Button("设置滴答清单") { openSection(.tickTick) }
            }
            SettingsRowDivider()
            routeRow(.collection, symbol: "bookmark", isOn: $routing.collection,
                     detail: "网页链接保存到指定位置。关闭此项也会暂停通过粘贴转录抖音视频。") {
                Button("设置网页收藏") { openSection(.collection) }
            }
        }
    }

    private func routeRow<Actions: View>(
        _ route: WorkspacePasteRoute, symbol: String, isOn: Binding<Bool>, detail: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsRowIcon(symbol: symbol, active: isOn.wrappedValue)
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: isOn) {
                    Text(route.title).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if route == .collection && isOn.wrappedValue && !webCollectionEnabled {
                    Text("请在「网页收藏」中打开总开关。").font(.callout).foregroundStyle(.orange)
                }
                HStack(spacing: 10) { actions() }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}
