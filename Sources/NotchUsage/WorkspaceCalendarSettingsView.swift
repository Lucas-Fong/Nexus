import AppKit
import SwiftUI
import NotchUsageCore

struct WorkspaceCalendarSettingsView: View {
    @ObservedObject var localModel: LocalCalendarModel
    @ObservedObject var weComModel: WeComCalendarModel
    @Binding var provider: WorkspaceCalendarProvider
    @Binding var enabled: Bool
    @Binding var localSourceIDs: Set<String>
    @Binding var weComSourceID: String?

    var body: some View {
        GroupBox("日历来源") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("日历来源", selection: $provider) {
                    ForEach(WorkspaceCalendarProvider.allCases) { Text($0.title).tag($0) }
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
