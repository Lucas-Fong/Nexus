import SwiftUI
import NotchUsageCore

struct FlomoConfigurationView: View {
    let store: FileFlomoConfigurationStore
    @State private var webhook = ""
    @State private var isConfigured = false
    @State private var error: String?

    var body: some View {
        GroupBox("记录 API") {
            VStack(alignment: .leading, spacing: 12) {
                Text(isConfigured ? "已保存记录 API。可在快速记录中选择 Flomo。" : "粘贴 Flomo 网页版提供的记录 API 链接。")
                Text("记录 API 需要 Flomo PRO 或 MAX 会员权限。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Link("打开 Flomo 记录 API 设置", destination: URL(string: "https://flomoapp.com/mine?source=incoming_webhook")!)
                TokenSecureField(text: $webhook, placeholder: isConfigured ? "粘贴新链接以替换" : "粘贴记录 API 链接（HTTPS）")
                    .frame(height: 24)
                HStack {
                    Button("保存配置", action: save)
                        .disabled(webhook.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if isConfigured {
                        Button("移除配置", role: .destructive, action: clear)
                    }
                }
                if let error {
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }
            .padding(.top, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            do {
                isConfigured = try store.load() != nil
                error = nil
            } catch {
                self.error = "无法读取已保存的 Flomo 配置。"
            }
        }
    }

    private func save() {
        do {
            try store.save(webhook)
            webhook = ""
            isConfigured = true
            error = nil
        } catch FlomoQuickCaptureError.invalidWebhook {
            error = "请粘贴 Flomo 提供的完整记录 API 链接。"
        } catch {
            self.error = "无法在本机保存 Flomo 配置。"
        }
    }

    private func clear() {
        do {
            try store.clear()
            webhook = ""
            isConfigured = false
            error = nil
        } catch {
            self.error = "无法移除本机的 Flomo 配置。"
        }
    }
}
