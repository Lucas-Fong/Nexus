import NotchUsageCore
import SwiftUI

struct DouyinSpeechSettingsView: View {
    let mode: DouyinSpeechMode
    let store: DouyinSpeechConfigurationStore

    @Environment(\.dismiss) private var dismiss
    @State private var region: DouyinQwenRegion = .beijing
    @State private var apiKey = ""
    @FocusState private var qwenKeyFocused: Bool
    @State private var isConfigured = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(mode.title).font(.title2.bold())
            Picker("接入平台", selection: $region) {
                ForEach(availableRegions) { region in Text(region.title).tag(region) }
            }
            SecureField("转录 API Key", text: $apiKey)
                .focused($qwenKeyFocused)
            HStack {
                Link("API Key 获取指南", destination: qwenKeyGuide)
                Link("免费额度", destination: qwenQuotaGuide)
            }
            if let price = mode.pricePerMinute(in: region) {
                Text("按量标价 \(price)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text(platformHelp)
                .font(.callout).foregroundStyle(.secondary)
            Text(credentialHelp)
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
                    .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 470)
        .onAppear {
            do {
                let configuration = try store.load()
                isConfigured = (try? configuration.route(for: mode)) != nil
                if !availableRegions.contains(configuration.qwenRegion) {
                    region = .beijing
                    error = DouyinCloudSpeechError.paraformerRegionUnavailable.localizedDescription
                } else {
                    region = mode == .qwenAudioFlash && !isConfigured ? .qwenPlatform : configuration.qwenRegion
                }
                qwenKeyFocused = true
            } catch {
                self.error = "无法读取本机的转录服务凭证。"
            }
        }
    }

    private var availableRegions: [DouyinQwenRegion] {
        DouyinQwenRegion.allCases.filter { mode != .paraformer || $0.supportsParaformer }
    }

    private var platformHelp: String {
        switch mode {
        case .qwenAudioFlash:
            "选择创建 Key 的平台。此模型单次最多处理 5 分钟，Nexus 会自动切分较长的音轨。"
        case .paraformer:
            "与千问转录共用接入平台和 API Key。更换或移除凭证也会影响千问转录。"
        default:
            "选择创建 Key 的平台和地域。音轨会在所选服务的临时存储中保留至多 48 小时。"
        }
    }

    private var credentialHelp: String {
        if isConfigured { return "已保存凭证。重新填写可替换凭证。" }
        return mode == .paraformer
            ? "凭证保存在这台 Mac 上。按识别到的语音时长计费。"
            : "凭证保存在这台 Mac 上。转录按上传的音频时长计费。"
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
            if remove {
                configuration.qwenKey = ""
            } else {
                configuration.qwenRegion = region
                configuration.qwenKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                _ = try configuration.route(for: mode)
            }
            try store.save(configuration)
            dismiss()
        } catch let error as DouyinCloudSpeechError {
            self.error = error.localizedDescription
        } catch {
            self.error = "无法更新本机的转录服务凭证。"
        }
    }
}
