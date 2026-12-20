import SwiftUI
import NotchUsageCore

struct CollectionConfigurationView: View {
    private let store: any CollectionConfigurationStoring
    @State private var presentation: CollectionConfigurationPresentation
    @State private var showsAPISettings = false
    @State private var confirmsDisconnect = false

    init(store: any CollectionConfigurationStoring) {
        self.store = store
        _presentation = State(initialValue: CollectionConfigurationPresentation(store: store))
    }

    var body: some View {
        SettingsListGroup(title: "连接") {
            SettingsDetailRow(symbol: "link", title: "收藏 API", detail: apiSummary,
                              status: presentation.savedFolder == nil ? "未配置" : "已配置",
                              active: presentation.savedFolder != nil, detailLineLimit: 2) {
                showsAPISettings = true
            }
        }
        .sheet(isPresented: $showsAPISettings, onDismiss: resetDraft) {
            SettingsDetailSheet(title: "Cubox 收藏 API", doneShortcut: .cancelAction) { apiSettings }
        }
        .onDisappear(perform: resetDraft)
    }

    private var apiSummary: String {
        guard let folder = presentation.savedFolder else { return "保存 Cubox 收藏 API 链接后可用于网页收藏。" }
        return folder.isEmpty ? "保存到 Cubox 收件箱。" : "默认收藏夹 · \(folder)"
    }

    private var hasInvalidInput: Bool {
        !presentation.apiURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !presentation.canSave
    }

    private var apiSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("收藏 API 链接")
                    .font(.subheadline.weight(.medium))
                TokenSecureField(text: $presentation.apiURL, placeholder: "粘贴 Cubox API 链接")
                    .frame(height: 26)
                Text("修改配置时请重新粘贴完整链接。链接仅保存在 Nexus 的本机配置文件中。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("默认收藏夹（可选）")
                    .font(.subheadline.weight(.medium))
                TextField("留空则进入收件箱", text: $presentation.folder)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("默认收藏夹")
                Text("此名称会随收藏请求发送，留空时省略该字段。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(hasInvalidInput ? "请输入有效的 HTTPS API 链接。" : presentation.statusMessage)
                .font(.callout)
                .foregroundStyle(hasInvalidInput ? Color.orange : statusColor)
            HStack(spacing: 12) {
                Spacer()
                if presentation.savedFolder != nil {
                    Button("断开 Cubox", role: .destructive) { confirmsDisconnect = true }
                }
                Button("保存配置") {
                    _ = presentation.save(to: store)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!presentation.canSave)
            }
        }
        .alert("断开 Cubox 连接？", isPresented: $confirmsDisconnect) {
            Button("取消", role: .cancel) {}
            Button("断开连接", role: .destructive) { _ = presentation.disconnect(using: store) }
        } message: {
            Text("Nexus 将移除本机的收藏 API 链接和默认收藏夹设置。Cubox 中已有的收藏会保留。")
        }
    }

    private func resetDraft() {
        presentation.apiURL = ""
        presentation.folder = presentation.savedFolder ?? ""
    }

    private var statusColor: Color {
        switch presentation.status {
        case .saved, .configured:
            .green
        case .invalidAPIURL, .saveFailed:
            .orange
        case .unconfigured:
            .secondary
        }
    }
}
