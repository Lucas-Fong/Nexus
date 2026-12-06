import SwiftUI
import NotchUsageCore

struct CollectionConfigurationView: View {
    private let store: any CollectionConfigurationStoring
    @State private var presentation: CollectionConfigurationPresentation

    init(store: any CollectionConfigurationStoring) {
        self.store = store
        _presentation = State(initialValue: CollectionConfigurationPresentation(store: store))
    }

    var body: some View {
        GroupBox("收藏 API") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("收藏 API 链接")
                        .font(.subheadline.weight(.medium))
                    TokenSecureField(
                        text: $presentation.apiURL,
                        placeholder: "粘贴 Cubox API 链接"
                    )
                    .frame(height: 26)
                    Text("保存后不会回显；修改时请重新粘贴完整链接。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("默认收藏夹（可选）")
                        .font(.subheadline.weight(.medium))
                    TextField("留空则进入收件箱", text: $presentation.folder)
                    Text("此名称会随收藏请求发送；留空时不发送该字段。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    Text(presentation.statusMessage)
                        .font(.caption)
                        .foregroundStyle(statusColor)
                    Spacer()
                    Button("断开 Cubox", role: .destructive) {
                        _ = presentation.disconnect(using: store)
                    }
                    .disabled(presentation.status == .unconfigured)
                    Button("保存配置") {
                        _ = presentation.save(to: store)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!presentation.canSave)
                }

                Text("API 链接仅保存在 Nexus 的本机配置文件中；不会写入钥匙串、UserDefaults、环境变量或 Cubox 客户端。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onDisappear { presentation.apiURL = "" }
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
