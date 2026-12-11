import AppKit
import ApplicationServices
import SwiftUI
import NotchUsageCore

struct WorkspacePermissionSettingsView: View {
    @ObservedObject var localCalendar: LocalCalendarModel
    let onSelectService: (PopupWorkspaceSettingsSection) -> Void
    @State private var accessibilityGranted = AXIsProcessTrusted()

    private var services: [PopupWorkspaceSettingsSection] {
        PopupWorkspaceSettingsSection.sections(in: .aiPlatforms).filter { $0 != .navi }
            + PopupWorkspaceSettingsSection.sections(in: .tools)
    }

    var body: some View {
        accessibilitySettings
        calendarSettings
        GroupBox("第三方服务授权") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), alignment: .leading)], alignment: .leading) {
                ForEach(services) { service in
                    Button {
                        onSelectService(service)
                    } label: {
                        HStack(spacing: 6) {
                            WorkspaceApplicationIconView(icon: service.sidebarIcon, size: 18)
                            Text(service == .calendar ? "企业微信日历" : service.rawValue)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private var accessibilitySettings: some View {
        GroupBox("辅助功能") {
            VStack(alignment: .leading, spacing: 8) {
                status(accessibilityGranted ? "已授权" : "未授权", granted: accessibilityGranted)
                Text("让 Nexus 在后台读取 Navi 回复、提交消息和停止生成。")
                    .font(.callout).foregroundStyle(.secondary)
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
                if !accessibilityGranted {
                    Text("在系统设置中添加或启用当前运行的 Nexus。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("在访达定位 Nexus") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .help(Bundle.main.bundlePath)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private var calendarSettings: some View {
        GroupBox("本地日历") {
            VStack(alignment: .leading, spacing: 8) {
                status(localCalendar.canRead ? "已授权" : "未获得读取权限", granted: localCalendar.canRead)
                Text("在工作台显示 macOS 日程。")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    if localCalendar.canRequestAccess {
                        Button("申请读取本地日历") { Task { await localCalendar.requestAccess() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(localCalendar.isRequestingAccess)
                    }
                    Button("打开日历系统设置") { openPrivacyPane("Calendars") }
                }
                if localCalendar.isRequestingAccess {
                    ProgressView("等待 macOS 日历授权…").controlSize(.small)
                }
                if let error = localCalendar.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private func status(_ title: String, granted: Bool) -> some View {
        Label(title, systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
            .font(.callout.weight(.medium))
            .foregroundStyle(granted ? .green : .secondary)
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
