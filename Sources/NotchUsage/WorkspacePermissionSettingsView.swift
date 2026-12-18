import AppKit
import ApplicationServices
import SwiftUI
import NotchUsageCore

struct WorkspacePermissionSettingsView: View {
    private enum Detail: Hashable, Identifiable {
        case accessibility, calendar, services(PopupWorkspaceSettingsSidebarGroup)
        var id: Self { self }
    }

    @Environment(\.workspaceAccent) private var accent
    @ObservedObject var localCalendar: LocalCalendarModel
    let onSelectService: (PopupWorkspaceSettingsSection) -> Void
    @State private var accessibilityGranted = AXIsProcessTrusted()
    @State private var detail: Detail?
    @State private var destination: PopupWorkspaceSettingsSection?
    @State private var hoveredService: PopupWorkspaceSettingsSection?

    private var calendarStatus: String {
        if localCalendar.isRequestingAccess { return "等待授权" }
        if localCalendar.canRead { return "已授权" }
        if #available(macOS 14, *), localCalendar.authorization == .writeOnly { return "仅可写入" }
        return "未授权"
    }

    private var calendarDetail: String {
        if !localCalendar.allowsSourceDiscovery { return "内测版尚未启用本地日历，不会读取日程" }
        return localCalendar.errorMessage ?? (localCalendar.canRead
            ? "在工作台查看日程，向所选日历添加日程" : "需要完全访问权限才能显示和添加本地日程")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsListGroup(title: "macOS 权限") {
                SettingsDetailRow(symbol: "accessibility", title: "辅助功能",
                                  detail: "让 Nexus 在后台向 Navi 发消息、读取回复和停止生成",
                                  status: accessibilityGranted ? "已授权" : "未授权",
                                  active: accessibilityGranted) { detail = .accessibility }
                SettingsRowDivider()
                SettingsDetailRow(symbol: "calendar", title: "本地日历",
                                  detail: calendarDetail,
                                  status: localCalendar.allowsSourceDiscovery ? calendarStatus : "未启用",
                                  active: localCalendar.allowsSourceDiscovery && localCalendar.canRead) { detail = .calendar }
            }

            SettingsListGroup(title: "第三方服务授权") {
                serviceRow(.aiPlatforms, symbol: "sparkles")
                SettingsRowDivider()
                serviceRow(.tools, symbol: "wrench.and.screwdriver")
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .sheet(item: $detail, onDismiss: {
            if let destination {
                self.destination = nil
                onSelectService(destination)
            }
        }) { item in
            switch item {
            case .accessibility: accessibilitySettings
            case .calendar: calendarSettings
            case .services(let group): serviceList(group)
            }
        }
    }

    private func services(in group: PopupWorkspaceSettingsSidebarGroup) -> [PopupWorkspaceSettingsSection] {
        PopupWorkspaceSettingsSection.sections(in: group).filter { $0 != .navi }
    }

    private func name(for service: PopupWorkspaceSettingsSection) -> String {
        service == .calendar ? "企业微信日历" : service.rawValue
    }

    private func serviceRow(_ group: PopupWorkspaceSettingsSidebarGroup, symbol: String) -> some View {
        let items = services(in: group)
        let summary = items.prefix(3).map(name).joined(separator: "、") + (items.count > 3 ? " 等" : "")
        return SettingsDetailRow(symbol: symbol, title: group.rawValue, detail: summary,
                                 status: "\(items.count) 项") { detail = .services(group) }
    }

    private func serviceList(_ group: PopupWorkspaceSettingsSidebarGroup) -> some View {
        let items = services(in: group)
        return SettingsDetailSheet(title: group.rawValue) {
            Text("选择服务，前往对应的设置页管理连接和授权。")
                .font(.callout).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(items) { service in
                    if service != items.first { Divider().padding(.leading, 46) }
                    Button {
                        destination = service
                        detail = nil
                    } label: {
                        HStack(spacing: 10) {
                            WorkspaceApplicationIconView(icon: service.sidebarIcon, size: 22)
                            Text(name(for: service))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 42).contentShape(Rectangle())
                        .background(hoveredService == service ? accent.opacity(0.06) : Color.clear)
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveredService = $0 ? service : nil }
                    .accessibilityLabel("前往\(name(for: service))设置")
                }
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var accessibilitySettings: some View {
        SettingsDetailSheet(title: "辅助功能") {
            status(accessibilityGranted ? "已授权" : "未授权", granted: accessibilityGranted)
            if !accessibilityGranted {
                Text("在系统设置中添加或启用 \(NexusEdition.current.displayName)。")
                    .font(.callout).foregroundStyle(.secondary)
                Button("在访达定位 \(NexusEdition.current.displayName)") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                .help(Bundle.main.bundlePath)
            }
            HStack {
                if !accessibilityGranted {
                    Button("申请辅助功能") {
                        let options = ["AXTrustedCheckOptionPrompt": true]
                        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
                        refresh()
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("打开辅助功能系统设置") { openPrivacyPane("Accessibility") }
            }
        }
    }

    private var calendarSettings: some View {
        SettingsDetailSheet(title: "本地日历") {
            status("macOS " + calendarStatus, granted: localCalendar.canRead)
            Text("在「工具 → 日历」中启用本地来源并选择日历。只有已勾选且可写的本地日历可添加日程。企微 CalDAV 使用独立授权。")
                .font(.callout).foregroundStyle(.secondary)
            if !localCalendar.allowsSourceDiscovery {
                Button("前往日历设置") {
                    destination = .calendar
                    detail = nil
                }
            }
            HStack {
                if localCalendar.canRequestAccess {
                    Button("申请日历完全访问权限") { Task { await localCalendar.requestAccess() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(localCalendar.isRequestingAccess)
                }
                Button("打开日历系统设置") { openPrivacyPane("Calendars") }
            }
            if localCalendar.isRequestingAccess {
                ProgressView("等待 macOS 日历授权…").controlSize(.small)
            }
            if let error = localCalendar.errorMessage {
                Text(error).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func status(_ title: String, granted: Bool) -> some View {
        Label(title, systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
            .font(.callout.weight(.medium))
            .foregroundStyle(granted ? accent : .secondary)
    }

    private func openPrivacyPane(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    private func refresh() {
        accessibilityGranted = AXIsProcessTrusted()
        localCalendar.refreshAuthorization()
    }
}
