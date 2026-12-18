import NotchUsageCore
import SwiftUI

struct DouyinCollectionSettingsView: View {
    private enum CredentialStatus: String {
        case saved = "已保存凭证"
        case missing = "待配置凭证"
        case unsupportedRegion = "需更换地域"
        case unreadable = "凭证读取失败"

        var detail: String {
            switch self {
            case .unsupportedRegion: "Paraformer v2 需要千问 AI 平台或百炼北京地域的凭证。"
            case .unreadable: "无法读取已保存的凭证。"
            case .saved, .missing: rawValue
            }
        }
    }

    @Binding var routing: WorkspacePasteRouting
    @Binding var defaultMode: DouyinSpeechMode
    let collectionEnabled: Bool

    private let store = DouyinSpeechConfigurationStore()
    @State private var showsSettings = false
    @State private var serviceSettings: DouyinSpeechMode?
    @State private var credentialStatus: CredentialStatus?
    @State private var pricePerMinute: String?

    var body: some View {
        let summary = WebCollectionOptionSummary(douyin: defaultMode, routing: routing, collectionEnabled: collectionEnabled)
        let detail = if summary.active, let credentialStatus {
            "\(summary.detail) · \(credentialStatus.rawValue)"
        } else {
            summary.detail
        }
        SettingsDetailRow(symbol: "waveform", title: "抖音转录", detail: detail,
                          status: summary.status, active: summary.active) {
            showsSettings = true
        }
        .disabled(!collectionEnabled)
        .onAppear(perform: updateCredentialStatus)
        .onChange(of: defaultMode) { _ in updateCredentialStatus() }
        .sheet(isPresented: $showsSettings) {
            SettingsDetailSheet(title: "抖音转录") {
                transcriptionSettings.disabled(!collectionEnabled)
            }
        }
    }

    private var transcriptionSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $routing.douyin) {
                Text("通过粘贴转录抖音视频").frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            if routing.douyin && !routing.collection {
                Text("请在「粘贴」中启用网页收藏，才能粘贴抖音链接。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            Picker("默认转录服务", selection: $defaultMode) {
                ForEach(DouyinSpeechMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("douyin-default-speech-service")
            if defaultMode.isCloud {
                Button("设置转录服务凭证…") { serviceSettings = defaultMode }
            }
            if let credentialStatus {
                Text(credentialStatus.detail).font(.callout).foregroundStyle(.secondary)
            }
            if let pricePerMinute {
                Text("按量标价 \(pricePerMinute)").font(.caption).foregroundStyle(.secondary)
            }
            Text(defaultMode.isCloud
                ? "粘贴抖音链接会在后台上传音轨并按所选服务计费。转录完成后弹出预览，由你确认是否保存。"
                : "粘贴抖音链接会使用 macOS 语音模型后台转录，完成后弹出预览，由你确认是否保存。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .sheet(item: $serviceSettings, onDismiss: updateCredentialStatus) { mode in
            DouyinSpeechSettingsView(mode: mode, store: store)
        }
    }

    private func updateCredentialStatus() {
        pricePerMinute = nil
        guard defaultMode.isCloud else {
            credentialStatus = nil
            return
        }
        do {
            let configuration = try store.load()
            pricePerMinute = defaultMode.pricePerMinute(in: configuration.qwenRegion)
            _ = try configuration.route(for: defaultMode)
            credentialStatus = .saved
        } catch DouyinCloudSpeechError.paraformerRegionUnavailable {
            credentialStatus = .unsupportedRegion
        } catch DouyinCloudSpeechError.notConfigured {
            credentialStatus = .missing
        } catch {
            credentialStatus = .unreadable
        }
    }
}
