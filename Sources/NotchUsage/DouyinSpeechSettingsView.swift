import NotchUsageCore
import SwiftUI

struct DouyinSpeechSettingsView: View {
    let mode: DouyinSpeechMode
    let store: DouyinSpeechConfigurationStore

    @Environment(\.dismiss) private var dismiss
    @State private var region: DouyinQwenRegion = .beijing
    @State private var apiKey = ""
    @State private var appID = ""
    @State private var secretID = ""
    @State private var secretKey = ""
    @State private var isConfigured = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(mode.title).font(.title2.bold())
            if mode == .qwen {
                Picker("百炼地域", selection: $region) {
                    ForEach(DouyinQwenRegion.allCases) { region in Text(region.title).tag(region) }
                }
                SecureField("百炼 API Key", text: $apiKey)
                Link("百炼 API Key 获取指南", destination: URL(string: "https://help.aliyun.com/zh/model-studio/get-api-key")!)
                Text("选择与 Key 一致的地域。转录音轨在百炼临时存储中保留至多 48 小时。")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                TextField("腾讯云 APPID", text: $appID)
                SecureField("SecretId", text: $secretID)
                SecureField("SecretKey", text: $secretKey)
                Link("腾讯云开通及密钥指南", destination: URL(string: "https://cloud.tencent.com/document/api/1093/52097")!)
            }
            Text(isConfigured ? "已保存凭证。重新填写可替换凭证。" : "凭证保存在这台 Mac 上，转录按上传的音频时长计费。")
                .font(.callout).foregroundStyle(.secondary)
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            }
            HStack {
                if isConfigured {
                    Button("移除凭证", role: .destructive) { update(remove: true) }
                }
                Spacer()
                Button("关闭") { dismiss() }
                Button("保存凭证") { update(remove: false) }
                    .buttonStyle(.borderedProminent)
                    .disabled(mode == .qwen ? apiKey.isEmpty : appID.isEmpty || secretID.isEmpty || secretKey.isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 470)
        .onAppear {
            do {
                let configuration = try store.load()
                region = configuration.qwenRegion
                isConfigured = (try? configuration.route(for: mode)) != nil
            } catch {
                self.error = "无法读取本机的转录服务凭证。"
            }
        }
    }

    private func update(remove: Bool) {
        do {
            var configuration = try store.load()
            if mode == .qwen {
                configuration.qwenRegion = region
                configuration.qwenKey = remove ? "" : apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                configuration.tencentAppID = remove ? "" : appID.trimmingCharacters(in: .whitespacesAndNewlines)
                configuration.tencentSecretID = remove ? "" : secretID.trimmingCharacters(in: .whitespacesAndNewlines)
                configuration.tencentSecretKey = remove ? "" : secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !remove { _ = try configuration.route(for: mode) }
            try store.save(configuration)
            dismiss()
        } catch let error as DouyinCloudSpeechError {
            self.error = error.localizedDescription
        } catch {
            self.error = "无法更新本机的转录服务凭证。"
        }
    }
}
