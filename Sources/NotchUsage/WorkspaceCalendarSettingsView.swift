import AppKit
import SwiftUI
import NotchUsageCore

struct WorkspaceCalendarSettingsView: View {
    @ObservedObject var localModel: LocalCalendarModel
    @ObservedObject var weComModel: WeComCalendarModel
    @ObservedObject var weComCLIModel: WeComCLICalendarModel
    @Binding var providers: Set<WorkspaceCalendarProvider>
    @Binding var enabled: Bool
    @Binding var localSourceIDs: Set<String>
    @Binding var weComSourceIDs: Set<String>
    @Binding var weComCLISourceID: String?
    let openPermissions: () -> Void
    @State private var confirmsCLIDisconnect = false

    @State private var editingSource: WorkspaceCalendarProvider?
    @Environment(\.workspaceAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Toggle(isOn: $enabled) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("在工作台显示日历").font(.headline)
                    if !enabled {
                        Text("日历已隐藏，保留各来源的设置。")
                            .font(.callout).foregroundStyle(.secondary)
                    } else if providers.isEmpty {
                        Text("请在下方启用至少一个来源。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 9) {
                Text("日历来源").font(.headline).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(WorkspaceCalendarProvider.allCases) { source in
                        if source != .local { Divider().padding(.leading, 60) }
                        CalendarSourceRow(source: source, active: providers.contains(source),
                                          detail: summary(for: source)) {
                            editingSource = source
                        }
                    }
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .task { if providers.contains(.local) { localModel.loadSources() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if providers.contains(.local) { localModel.loadSources() }
        }
        .sheet(item: $editingSource) { source in
            sourceSettings(source)
        }
    }

    private var localItems: [CalendarSelection.Item] {
        localModel.sources.map(\.selectionItem)
    }

    private func summary(for source: WorkspaceCalendarProvider) -> String {
        switch source {
        case .local:
            guard providers.contains(.local) else { return "显示和添加这台 Mac 上的日程" }
            guard localModel.canRead else { return "需要日历完全访问权限" }
            return CalendarSelection(items: localItems, selectedIDs: localSourceIDs).summary
        case .weCom:
            guard providers.contains(.weCom) else { return "使用企业微信同步账号和密码" }
            guard weComModel.hasSavedConnection else { return "待连接企业微信" }
            if weComModel.isConnecting && weComModel.sources.isEmpty { return "正在更新日历列表…" }
            return CalendarSelection(items: weComModel.calendarItems, selectedIDs: weComSourceIDs).summary
        case .weComCLI:
            guard providers.contains(.weComCLI) else { return "使用企业微信扫码授权" }
            guard weComCLIModel.isConnected else { return "待扫码授权" }
            guard let id = weComCLISourceID else { return "尚未选择日历" }
            return weComCLIModel.sources.first(where: { $0.id == id })?.title ?? "已选 1 个日历"
        }
    }

    private func sourceSettings(_ source: WorkspaceCalendarProvider) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(source.settingsTitle).font(.title3.bold())
                Spacer()
                Button("完成") { editingSource = nil }
                    .keyboardShortcut(.defaultAction)
            }
            Toggle(isOn: Binding(
                get: { providers.contains(source) },
                set: { on in
                    if on { providers.insert(source) }
                    else { providers.remove(source) }
                }
            )) {
                Text("启用此来源").frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .accessibilityLabel("启用\(source.settingsTitle)")
            if !providers.contains(source) {
                Text("启用后可配置日历。停用时保留连接和已选日历。")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                if !enabled {
                    Text("工作台日历已关闭。打开「在工作台显示日历」后即可显示所选日程。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Divider()
                switch source {
                case .local: localSettings
                case .weCom: WeComCalendarSettingsView(model: weComModel, sourceIDs: $weComSourceIDs)
                case .weComCLI: cliSettings
                }
            }
        }
        .padding(22)
        .frame(width: 460)
    }

    private var cliSettings: some View {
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
                Text("用企业微信扫码，在手机上确认日程读取权限。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("企微 CLI 仅用于同步日程。如需直接添加，请在「企微 CalDAV」中选择可写日历。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let message = weComCLIModel.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            Picker("选择日历", selection: $weComCLISourceID) {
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
        VStack(alignment: .leading, spacing: 14) {
            if !localModel.canRead {
                Text("请先允许 Nexus 完全访问本地日历。").foregroundStyle(.secondary)
            } else if localModel.sources.isEmpty {
                Text("这台 Mac 暂无可读取的日历。").foregroundStyle(.secondary)
            } else {
                CalendarSelectionList(items: localItems, selectedIDs: $localSourceIDs)
            }
            Button("管理日历权限") {
                editingSource = nil
                openPermissions()
            }
            .help("打开 Nexus 的应用权限")
        }
        .onAppear { localModel.loadSources() }
    }
}

private struct CalendarSourceRow: View {
    let source: WorkspaceCalendarProvider
    let active: Bool
    let detail: String
    let action: () -> Void

    @Environment(\.workspaceAccent) private var accent
    @State private var hovering = false

    private var symbol: String {
        switch source {
        case .local: "desktopcomputer"
        case .weCom: "calendar.badge.clock"
        case .weComCLI: "terminal"
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(active ? accent : .secondary)
                    .frame(width: 32, height: 32)
                    .background((active ? accent : Color.secondary).opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(source.settingsTitle).fontWeight(.medium)
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(active ? "已启用" : "未启用")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(active ? accent : .secondary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
            .background(hovering ? accent.opacity(0.06) : Color.clear)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("管理\(source.settingsTitle)")
        .accessibilityValue("\(active ? "已启用" : "未启用")，\(detail)")
        .help("管理\(source.settingsTitle)")
    }
}
