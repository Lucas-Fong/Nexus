import NotchUsageCore
import SwiftUI

struct DouyinSpeechSettingsView: View {
    let mode: DouyinSpeechMode
    let store: DouyinSpeechConfigurationStore

    @Environment(\.dismiss) private var dismiss
    @State private var region: DouyinQwenRegion = .beijing
    @State private var apiKey = ""
    @FocusState private var qwenKeyFocused: Bool
    @State private var appID = ""
    @State private var secretID = ""
    @State private var secretKey = ""
    @State private var isConfigured = false
    @State private var usesLegacyDoubao = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(mode.title).font(.title2.bold())
            if mode.usesQwen {
                Picker("接入平台", selection: $region) {
                    ForEach(DouyinQwenRegion.allCases) { region in Text(region.title).tag(region) }
                }
                SecureField("千问 API Key", text: $apiKey)
                    .focused($qwenKeyFocused)
                HStack {
                    Link("API Key 获取指南", destination: qwenKeyGuide)
                    Link("免费额度", destination: qwenQuotaGuide)
                }
                Text(mode == .qwenAudioFlash
                    ? "选择创建 Key 的平台。此模型单次最多处理 5 分钟，Nexus 会自动切分较长的音轨。"
                    : "选择创建 Key 的平台和地域。音轨会在所选服务的临时存储中保留至多 48 小时。")
                    .font(.callout).foregroundStyle(.secondary)
            } else if mode == .doubao {
                Toggle("使用旧版控制台凭证", isOn: $usesLegacyDoubao)
                if usesLegacyDoubao {
                    TextField("App ID", text: $appID)
                    SecureField("Access Token", text: $apiKey)
                } else {
                    SecureField("豆包语音 API Key", text: $apiKey)
                }
                Link("豆包语音接入指南", destination: URL(string: "https://docs.volcengine.com/docs/doubao-voice/recording-file-recognition-lite-http?lang=zh")!)
                Text("请在火山引擎开通录音文件识别极速版。")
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
                    .disabled(!canSave)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 470)
        .onAppear {
            do {
                let configuration = try store.load()
                isConfigured = (try? configuration.route(for: mode)) != nil
                region = mode == .qwenAudioFlash && !isConfigured ? .qwenPlatform : configuration.qwenRegion
                qwenKeyFocused = mode.usesQwen
                if mode == .doubao {
                    usesLegacyDoubao = configuration.doubaoLegacyAppID != nil
                }
            } catch {
                self.error = "无法读取本机的转录服务凭证。"
            }
        }
    }

    private var canSave: Bool {
        if mode.usesQwen { return !apiKey.isEmpty }
        if mode == .doubao { return !apiKey.isEmpty && (!usesLegacyDoubao || !appID.isEmpty) }
        return !appID.isEmpty && !secretID.isEmpty && !secretKey.isEmpty
    }

    private var qwenKeyGuide: URL {
        URL(string: region == .qwenPlatform
            ? "https://platform.qianwenai.com/docs/api-reference/preparation/api-key"
            : "https://help.aliyun.com/zh/model-studio/get-api-key")!
    }

    private var qwenQuotaGuide: URL {
        URL(string: region == .qwenPlatform
            ? "https://platform.qianwenai.com/docs/resources/free-quota"
            : "https://help.aliyun.com/zh/model-studio/new-free-quota")!
    }

    private func update(remove: Bool) {
        do {
            var configuration = try store.load()
            if mode.usesQwen {
                configuration.qwenRegion = region
                configuration.qwenKey = remove ? "" : apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if mode == .doubao {
                configuration.doubaoAPIKey = remove ? nil : apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                configuration.doubaoLegacyAppID = remove || !usesLegacyDoubao
                    ? nil : appID.trimmingCharacters(in: .whitespacesAndNewlines)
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
