import AppKit
import NotchUsageCore
import SwiftUI

struct MuseSettingsView: View {
    @ObservedObject var model: MuseChatModel
    let displayDetail: String?
    @Binding var showsComposer: Bool

    var body: some View {
        AIPlatformSettings(
            title: "在工作台显示 Muse 对话框", displayDetail: displayDetail,
            isDisplayed: $showsComposer,
            connection: model.state.settingsSummary(issue: model.issue, version: model.version)
        ) {
            if model.canConnect {
                VStack(spacing: 8) {
                    Button(model.state == .disconnected || model.state == .authorizationRequired ? "连接 Muse CLI" : "重试连接") {
                        showsComposer = true
                        model.connect()
                    }
                    .buttonStyle(.borderedProminent)
                    if model.state == .waitingToRetry {
                        Button("停止自动重连", action: model.disconnect)
                    }
                }
            } else {
                Button(model.state == .opening ? "取消连接" : "断开 CLI", action: model.disconnect)
            }
        } options: {
            if let logURL = model.connectionLogURL {
                let available = FileManager.default.fileExists(atPath: logURL.path)
                SettingsListGroup(title: "连接监测") {
                    SettingsControlRow(
                        symbol: "doc.text", title: "连接日志",
                        detail: available ? "在本机保留最近 300 条连接、断开和重连记录" : "本机尚未生成连接日志",
                        active: available
                    ) {
                        Button("打开") { NSWorkspace.shared.open(logURL) }
                            .disabled(!available)
                            .accessibilityLabel("打开连接日志")
                    }
                }
            }
        }
    }
}
