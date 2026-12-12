import NotchUsageCore
import SwiftUI

struct DouyinCollectionSettingsView: View {
    @Binding var enabled: Bool
    @Binding var defaultMode: DouyinSpeechMode
    let openNotionSettings: () -> Void

    private let store = DouyinSpeechConfigurationStore()
    @State private var serviceSettings: DouyinSpeechMode?
    @State private var credentialStatus: String?

    var body: some View {
        GroupBox("抖音转录") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("通过粘贴转录抖音视频", isOn: $enabled)
                    .toggleStyle(.switch)
                Picker("默认转录服务", selection: $defaultMode) {
                    ForEach(DouyinSpeechMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("douyin-default-speech-service")
                HStack {
                    if defaultMode.isCloud {
                        Button("设置转录服务凭证…") { serviceSettings = defaultMode }
                    }
                    Button("设置 Notion", action: openNotionSettings)
                }
                if let credentialStatus {
                    Text(credentialStatus).font(.caption).foregroundStyle(.secondary)
                }
                Text(defaultMode.isCloud
                    ? "从工作台粘贴后，可预览来源链接并确认上传音轨。全文和截图可保存到 Notion「收藏笔记」。"
                    : "使用 macOS 的系统语音模型。全文和关键截图可保存到 Notion「收藏笔记」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .sheet(item: $serviceSettings, onDismiss: updateCredentialStatus) { mode in
            DouyinSpeechSettingsView(mode: mode, store: store)
        }
        .onAppear(perform: updateCredentialStatus)
        .onChange(of: defaultMode) { _ in updateCredentialStatus() }
    }

    private func updateCredentialStatus() {
        guard defaultMode.isCloud else {
            credentialStatus = nil
            return
        }
        do {
            let configuration = try store.load()
            credentialStatus = (try? configuration.route(for: defaultMode)) != nil ? "已保存凭证" : "待配置凭证"
        } catch {
            credentialStatus = "无法读取已保存的凭证。"
        }
    }
}
