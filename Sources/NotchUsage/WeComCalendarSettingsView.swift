import SwiftUI
import NotchUsageCore

extension WeComCalendarModel {
    var calendarItems: [CalendarSelection.Item] {
        sources.map { .init(id: $0.id, title: $0.title, isReadOnly: $0.allowsEventCreation == false) }
    }
}

struct WeComCalendarSettingsView: View {
    @ObservedObject var model: WeComCalendarModel
    @Binding var sourceIDs: Set<String>
    @State private var account = ""
    @State private var password = ""
    @State private var confirmsDisconnect = false

    private var syncAccount: String { account.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var syncPassword: String { password.trimmingCharacters(in: .newlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.hasSavedConnection {
                if !model.sources.isEmpty {
                    CalendarSelectionList(items: model.calendarItems, selectedIDs: $sourceIDs)
                    Text("勾选后可同步日程。企微确认有创建权限的日历还可直接添加日程，无需授权本地日历。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !model.isConnecting, model.sources.contains(where: { sourceIDs.contains($0.id) && $0.allowsEventCreation == nil }) {
                        Text("部分已选日历的创建权限尚未确认，可刷新日历列表核对。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else if !model.isConnecting && model.settingsMessage == nil {
                    Text("没有找到可用的日历。").foregroundStyle(.secondary)
                }
                HStack {
                    Button("刷新日历列表") { model.loadSources(force: true) }
                        .disabled(model.isConnecting)
                    Spacer()
                    Button("断开连接…") { confirmsDisconnect = true }
                }
            } else {
                connectionForm
            }
            if model.isConnecting {
                ProgressView(model.hasSavedConnection ? "正在更新日历列表…" : "正在连接企业微信日历…")
                    .controlSize(.small)
            } else if let message = model.settingsMessage {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { model.loadSources() }
        .alert("断开企微 CalDAV 连接？", isPresented: $confirmsDisconnect) {
            Button("取消", role: .cancel) {}
            Button("断开连接", role: .destructive) {
                if model.disconnect() { sourceIDs = [] }
            }
        } message: {
            Text("将清除本机保存的 CalDAV 账号、同步密码、日历选择和日程缓存。只想暂停同步时，可关闭「启用此来源」。")
        }
    }

    private var connectionForm: some View {
        Group {
            Text("在企业微信「工作台 → 日程 → 日程设置 → 同步至其他日历」获取同步账号和密码。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
                        sourceIDs.formIntersection(model.sources.map(\.id))
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isConnecting || syncAccount.isEmpty || syncPassword.isEmpty)
        }
    }
}
