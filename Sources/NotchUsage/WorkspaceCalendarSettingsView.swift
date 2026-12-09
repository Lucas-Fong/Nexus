import AppKit
import SwiftUI
import NotchUsageCore

struct WorkspaceCalendarSettingsView: View {
    @ObservedObject var localModel: LocalCalendarModel
    @ObservedObject var weComModel: WeComCalendarModel
    @ObservedObject var weComCLIModel: WeComCLICalendarModel
    @Binding var provider: WorkspaceCalendarProvider
    @Binding var enabled: Bool
    @Binding var localSourceIDs: Set<String>
    @Binding var weComSourceID: String?
    @Binding var weComCLISourceID: String?
    @State private var confirmsCLIDisconnect = false

    var body: some View {
        GroupBox("日历来源") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("日历来源", selection: $provider) {
                    ForEach(WorkspaceCalendarProvider.allCases) { source in
                        Text(source == .weCom ? "企微 CalDAV" : source.title).tag(source)
                    }
                }
                .pickerStyle(.segmented)
                Toggle("在工作台显示日历", isOn: $enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }

        switch provider {
        case .local: localSettings
        case .weCom: WeComCalendarSettingsView(model: weComModel, sourceID: $weComSourceID)
        case .weComCLI: cliSettings
        }
    }

    private var cliSettings: some View {
        GroupBox("企微 CLI 日历") {
            VStack(alignment: .leading, spacing: 12) {
                if weComCLIModel.isConnected {
                    HStack {
                        Label("已授权", systemImage: "checkmark.circle")
                        Spacer()
                        Button("取消授权") { confirmsCLIDisconnect = true }
                            .disabled(weComCLIModel.isDisconnecting)
                    }
                    if weComCLIModel.isDisconnecting {
                        ProgressView("正在取消授权…").controlSize(.small)
                    } else {
                        cliCalendarSelection
                    }
                } else if weComCLIModel.isAuthorizing {
                    cliAuthorizationCode
                } else {
                    Button("扫码授权") {
                        weComCLISourceID = nil
                        weComCLIModel.startAuthorization()
                    }
                    .buttonStyle(.borderedProminent)
                    Text("用企业微信扫码，在手机上确认日程读取权限。Nexus 使用该连接读取日程。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let message = weComCLIModel.message {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onAppear {
            weComCLIModel.refresh(sourceID: weComCLISourceID, discover: true)
        }
        .onDisappear { weComCLIModel.cancelAuthorization() }
        .alert("取消企微授权？", isPresented: $confirmsCLIDisconnect) {
            Button("保留授权", role: .cancel) {}
            Button("取消授权", role: .destructive) {
                Task { if await weComCLIModel.disconnect() { weComCLISourceID = nil } }
            }
        } message: {
            Text("Nexus 会停止同步并清除本机的企微 CLI 凭据和日程缓存。若要收回企业微信端的权限，请在企微中管理对应机器人的授权。")
        }
    }

    @ViewBuilder
    private var cliAuthorizationCode: some View {
        if let data = weComCLIModel.authorizationQRCode, let image = NSImage(data: data) {
            Text("请用手机企业微信扫一扫，并在手机上确认授权。")
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: 185, height: 185)
                .accessibilityLabel("企业微信授权二维码")
        } else {
            ProgressView("正在获取授权二维码…").controlSize(.small)
        }
        Button("取消扫码") { weComCLIModel.cancelAuthorization() }
    }

    private var cliCalendarSelection: some View {
        Group {
            Picker("工作台显示的日历", selection: $weComCLISourceID) {
                Text("请选择日历").tag(nil as String?)
                if let weComCLISourceID, !weComCLIModel.sources.contains(where: { $0.id == weComCLISourceID }) {
                    Text("已选企微日历").tag(Optional(weComCLISourceID))
                }
                ForEach(weComCLIModel.sources) { source in
                    Text(source.title).tag(Optional(source.id))
                }
            }
            Button("刷新日历列表") {
                weComCLIModel.refresh(sourceID: weComCLISourceID, force: true, discover: true)
            }
            .disabled(weComCLIModel.isRefreshing)
            if weComCLIModel.isRefreshing {
                ProgressView("正在同步企业微信日程…").controlSize(.small)
            }
            if let updated = weComCLIModel.lastSyncedAt {
                Text("上次同步 \(updated.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if weComCLIModel.sources.isEmpty && !weComCLIModel.isRefreshing && weComCLIModel.message == nil {
                Text("列表来自未来 7 天有日程的日历。").font(.caption).foregroundStyle(.secondary)
            }
            Text("每 \(WeComCLICalendarRefreshPolicy.automaticIntervalMinutes) 分钟自动同步今天起的日程。也可在日历卡片手动刷新。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var localSettings: some View {
        GroupBox("macOS 本地日历") {
            VStack(alignment: .leading, spacing: 12) {
                if localModel.canRead || !localModel.canRequestAccess {
                    Button("管理日历授权") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Text("在系统设置的「日历」中关闭 Nexus，可撤销对本地日历的访问。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if localModel.canRead {
                    localSources
                } else if localModel.canRequestAccess {
                    Button("授权读取本地日历") {
                        Task { await localModel.requestAccess() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(localModel.isRequestingAccess)
                    if localModel.isRequestingAccess {
                        ProgressView("等待 macOS 日历授权…").controlSize(.small)
                    }
                } else {
                    Text("Nexus 没有日历访问权限。")
                }
                if let error = localModel.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
                Text("将企微日程同步到 Mac 的「日历」后，可在这里选择对应日历。Nexus 使用授权来读取日程。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .task { localModel.loadSources() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            localModel.loadSources()
        }
    }

    private var localSources: some View {
        let visibleIDs = Set(localModel.sources.map(\.id))
        let unavailable = localSourceIDs.subtracting(visibleIDs)
        return VStack(alignment: .leading, spacing: 8) {
            if localModel.sources.isEmpty {
                Text("这台 Mac 的「日历」还没有可读取的日历。")
            } else {
                Text("工作台显示的日历").font(.subheadline.weight(.medium))
                ForEach(localModel.sources) { source in
                    Toggle(source.title, isOn: Binding(
                        get: { localSourceIDs.contains(source.id) },
                        set: { checked in
                            var updated = localSourceIDs
                            if checked { updated.insert(source.id) }
                            else { updated.remove(source.id) }
                            localSourceIDs = updated
                        }
                    ))
                    .toggleStyle(.checkbox)
                }
            }
            if !unavailable.isEmpty {
                Button("清除不可用的日历选择") { localSourceIDs.formIntersection(visibleIDs) }
                    .font(.caption)
            }
        }
    }
}
