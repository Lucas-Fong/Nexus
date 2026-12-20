import AppKit
import SwiftUI
import NotchUsageCore

struct FlomoConfigurationView: View {
    let store: FileFlomoConfigurationStore
    @State private var webhook = ""
    @State private var isConfigured = false
    @State private var error: String?
    @State private var loadFailed = false
    @State private var showsAPISettings = false
    @State private var confirmsRemoval = false

    var body: some View {
        SettingsListGroup(title: "连接") {
            SettingsDetailRow(symbol: "link", title: "记录 API", detail: apiSummary,
                              status: loadFailed ? "读取失败" : (isConfigured ? "已配置" : "未配置"),
                              active: isConfigured && !loadFailed, statusColor: loadFailed ? .orange : nil,
                              detailLineLimit: 2) {
                showsAPISettings = true
            }
        }
        .onAppear {
            do {
                isConfigured = try store.load() != nil
                loadFailed = false
                error = nil
            } catch {
                loadFailed = true
                self.error = "无法读取已保存的 Flomo 配置。"
            }
        }
        .sheet(isPresented: $showsAPISettings, onDismiss: { webhook = "" }) {
            SettingsDetailSheet(title: "Flomo 记录 API", doneShortcut: .cancelAction) { apiSettings }
        }
    }

    private var apiSummary: String {
        if loadFailed { return "请打开详情检查记录 API 配置。" }
        return isConfigured ? "可在速记中选择 Flomo。" : "保存 Flomo 记录 API 链接后可用于速记。"
    }

    private var apiSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("在 Flomo 网页版复制专属记录 API 链接。此功能需要 Flomo PRO 或 MAX 会员权限。")
                .font(.callout)
                .foregroundStyle(.secondary)
            Link("打开 Flomo 记录 API 设置", destination: URL(string: "https://flomoapp.com/mine?source=incoming_webhook")!)
            HStack(spacing: 8) {
                TokenSecureField(text: $webhook, placeholder: isConfigured ? "粘贴新链接以替换" : "粘贴记录 API 链接（HTTPS）")
                    .frame(height: 24)
                Button("粘贴链接", action: paste)
            }
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
            } else if isConfigured {
                Text("已保存记录 API 到本机。").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                if isConfigured {
                    Button("移除配置", role: .destructive) { confirmsRemoval = true }
                }
                Button("保存配置", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(webhook.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .alert("移除 Flomo 配置？", isPresented: $confirmsRemoval) {
            Button("取消", role: .cancel) {}
            Button("移除配置", role: .destructive, action: clear)
        } message: {
            Text("Nexus 将移除本机的记录 API 链接。Flomo 中已有的记录会保留。")
        }
    }

    private func paste() {
        guard let url = FlomoWebhookPasteboard.read(from: .general) else {
            error = "剪贴板中没有完整的 Flomo 记录 API 链接。请从 Flomo 网页版重新复制。"
            return
        }
        webhook = url.absoluteString
        error = nil
    }

    private func save() {
        do {
            try store.save(webhook)
            webhook = ""
            isConfigured = true
            loadFailed = false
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
            loadFailed = false
            error = nil
        } catch {
            self.error = "无法移除本机的 Flomo 配置。"
        }
    }
}
