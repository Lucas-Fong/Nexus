import SwiftUI
import NotchUsageCore

struct WeComCalendarSettingsView: View {
    @ObservedObject var model: WeComCalendarModel
    @Binding var sourceID: String?
    @State private var account = ""
    @State private var password = ""

    private var syncAccount: String { account.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var syncPassword: String { password.trimmingCharacters(in: .newlines) }

    var body: some View {
        GroupBox("企业微信日历") {
            VStack(alignment: .leading, spacing: 12) {
                if model.hasSavedConnection {
                    Label("已保存连接", systemImage: "checkmark.circle")
                        .font(.subheadline.weight(.medium))
                    if sourceID != nil || !model.sources.isEmpty {
                        Picker("工作台显示的日历", selection: $sourceID) {
                            Text("请选择日历").tag(nil as String?)
                            if let sourceID, !model.sources.contains(where: { $0.id == sourceID }) {
                                Text("已选企微日历").tag(Optional(sourceID))
                            }
                            ForEach(model.sources) { source in
                                Text(source.title).tag(Optional(source.id))
                            }
                        }
                    }
                    HStack {
                        Button("刷新日历列表") {
                            model.loadSources(selectedSourceID: sourceID, force: true)
                        }
                        .disabled(model.isConnecting)
                        Button("断开连接") {
                            if model.disconnect() { sourceID = nil }
                        }
                    }
                } else {
                    Text("手动连接")
                        .font(.subheadline.weight(.medium))
                    Text("在企业微信「工作台 → 日程 → 日程设置 → 同步至其他日历」获取同步账号和密码。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("企微日历同步账号", text: $account)
                        .disabled(model.isConnecting)
                    SecureField("企微日历同步密码", text: $password)
                        .disabled(model.isConnecting)
                    Button("连接并保存") {
                        let submittedAccount = syncAccount
                        let submittedPassword = syncPassword
                        Task {
                            if await model.connect(account: submittedAccount, password: submittedPassword) {
                                account = ""
                                password = ""
                                if !model.sources.contains(where: { $0.id == sourceID }) {
                                    sourceID = nil
                                }
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isConnecting || syncAccount.isEmpty || syncPassword.isEmpty)
                    Text("连接后选择工作台要显示的日历。Nexus 会自动同步所选日历。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if model.isConnecting {
                    ProgressView(model.hasSavedConnection ? "正在更新日历列表…" : "正在连接企业微信日历…")
                        .controlSize(.small)
                } else if let message = model.settingsMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onAppear { model.loadSources(selectedSourceID: sourceID) }
    }
}
