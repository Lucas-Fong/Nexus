import AppKit
import NotchUsageCore
import SwiftUI

struct MuseSettingsView: View {
    @ObservedObject var model: MuseChatModel
    @Binding var showsComposer: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("Muse CLI") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label(model.state.title, systemImage: "circle.fill")
                            .foregroundStyle(model.state == .connected ? Color.green : Color.secondary)
                        Spacer()
                        if model.canConnect {
                            Button(model.state == .disconnected || model.state == .authorizationRequired ? "连接 Muse CLI" : "重试连接") {
                                showsComposer = true
                                model.connect()
                            }
                            .buttonStyle(.borderedProminent)
                            if model.state == .waitingToRetry {
                                Button("停止自动重连", action: model.disconnect)
                            }
                        } else {
                            Button(model.state == .opening ? "取消连接" : "断开 CLI", action: model.disconnect)
                        }
                    }
                    if let issue = model.issue { Text(issue).font(.caption).foregroundStyle(.orange) }
                    if let version = model.version {
                        Text("muse-cli \(version)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    if model.state == .authorizationRequired {
                        Text("首次连接需要为社区 CLI 授权 Muse 网页登录会话。授权完成后，回到这里连接主聊天。")
                            .font(.callout).foregroundStyle(.secondary)
                        Link("查看 CLI 授权说明",
                             destination: URL(string: "https://github.com/nikships/muse-cli#log-in-once")!)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let logURL = model.connectionLogURL {
                GroupBox("连接监测") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("在本机保留最近 300 条连接、断开和重连记录。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button("打开连接日志") { NSWorkspace.shared.open(logURL) }
                            .disabled(!FileManager.default.fileExists(atPath: logURL.path))
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            GroupBox("刘海工作台") {
                Toggle("显示 Muse 对话框", isOn: $showsComposer)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
