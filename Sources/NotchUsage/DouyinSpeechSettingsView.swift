import NotchUsageCore
import SwiftUI

struct DouyinSpeechSettingsView: View {
    let mode: DouyinSpeechMode
    let store: DouyinSpeechConfigurationStore

    @Environment(\.dismiss) private var dismiss
    @State private var savedRegion: DouyinQwenRegion?
    @State private var region: DouyinQwenRegion = .beijing
    @State private var apiKey = ""
    @FocusState private var keyFocused: Bool
    @State private var isEditing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(mode.title).font(.title2.bold())
            if isEditing {
                editor
            } else if let savedRegion {
                credentialSummary(savedRegion)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            }
            actions
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 470)
        .onAppear(perform: loadCredential)
    }

    private func credentialSummary(_ savedRegion: DouyinQwenRegion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("已保存 API Key", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
            LabeledContent("接入平台", value: savedRegion.title)
            if !availableRegions.contains(savedRegion) {
                Text(DouyinCloudSpeechError.paraformerRegionUnavailable.localizedDescription)
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            pricing(for: savedRegion)
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(savedRegion == nil ? "尚未配置 API Key" : "更换 API Key")
                .font(.headline)
            Picker("接入平台", selection: $region) {
                ForEach(availableRegions) { region in Text(region.title).tag(region) }
            }
            SecureField(
                "API Key", text: $apiKey,
                prompt: Text(savedRegion == nil ? "输入 API Key" : "输入新的 API Key")
            )
            .focused($keyFocused)
            .onAppear { keyFocused = true }
            HStack {
                Link("API Key 获取指南", destination: qwenKeyGuide)
                Link("免费额度", destination: qwenQuotaGuide(for: region))
            }
            pricing(for: region, showsQuotaGuide: false)
            Text(platformHelp)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("凭证保存在这台 Mac 上。抖音的云端转录模型共用此凭证。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func pricing(for region: DouyinQwenRegion, showsQuotaGuide: Bool = true) -> some View {
        if let price = mode.pricePerMinute(in: region) {
            HStack {
                Text("按量标价 \(price)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if showsQuotaGuide {
                    Link("免费额度", destination: qwenQuotaGuide(for: region))
                }
            }
        }
    }

    private var actions: some View {
        HStack {
            if !isEditing, let savedRegion, availableRegions.contains(savedRegion) {
                Button("移除凭证", role: .destructive) { update(remove: true) }
            }
            Spacer()
            if isEditing {
                if savedRegion == nil {
                    Button("关闭") { dismiss() }
                } else {
                    Button("取消更换") {
                        apiKey = ""
                        error = nil
                        isEditing = false
                    }
                }
                Button("保存凭证") { update(remove: false) }
                    .buttonStyle(.borderedProminent)
                    .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                if let savedRegion {
                    Button("更换凭证…") { beginEditing(region: savedRegion) }
                }
                Button("关闭") { dismiss() }
            }
        }
    }

    private func loadCredential() {
        do {
            let configuration = try store.load()
            if (try? configuration.route(for: .qwen)) != nil {
                savedRegion = configuration.qwenRegion
            } else {
                beginEditing(region: mode == .qwenAudioFlash ? .qwenPlatform : configuration.qwenRegion)
            }
        } catch {
            self.error = "无法读取本机的转录服务凭证。"
        }
    }

    private func beginEditing(region: DouyinQwenRegion) {
        self.region = availableRegions.contains(region) ? region : .beijing
        apiKey = ""
        error = nil
        isEditing = true
    }

    private var availableRegions: [DouyinQwenRegion] {
        DouyinQwenRegion.allCases.filter { mode != .paraformer || $0.supportsParaformer }
    }

    private var platformHelp: String {
        switch mode {
        case .qwenAudioFlash:
            "选择创建 Key 的平台。此模型单次最多处理 5 分钟，Nexus 会自动切分较长的音轨。"
        case .paraformer:
            "选择创建 Key 的平台和地域。Paraformer v2 按识别到的语音时长计费。"
        default:
            "选择创建 Key 的平台和地域。音轨会在所选服务的临时存储中保留至多 48 小时。"
        }
    }

    private var qwenKeyGuide: URL {
        URL(string: region == .qwenPlatform
            ? "https://platform.qianwenai.com/docs/api-reference/preparation/api-key"
            : "https://help.aliyun.com/zh/model-studio/get-api-key")!
    }

    private func qwenQuotaGuide(for region: DouyinQwenRegion) -> URL {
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
