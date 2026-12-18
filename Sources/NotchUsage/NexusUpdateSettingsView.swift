import NotchUsageCore
import SwiftUI

struct NexusUpdateSettingsView: View {
    @State private var status: NexusUpdateStatus?
    @State private var checkError: String?
    @State private var isChecking = false

    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsPrimaryControl(title: versionText) {
                Button("检查更新") {
                    Task { await checkForUpdates() }
                }
                .buttonStyle(.bordered)
                .disabled(isChecking || version == nil)
            }
            if isChecking {
                ProgressView("正在检查更新…").controlSize(.small)
            } else if let status {
                switch status {
                case .upToDate:
                    Label("当前已是最新版本", systemImage: "checkmark.circle")
                case let .updateAvailable(version, page, hasDownload):
                    HStack {
                        Text(hasDownload ? "发现新版本 \(version)" : "发现新版本 \(version)，暂未找到安装包。")
                        Link(hasDownload ? "前往下载…" : "查看版本…", destination: page)
                    }
                }
            } else if let checkError {
                Label(checkError, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            }
        }
        .font(.callout)
    }

    private var versionText: String {
        guard let version else { return "当前版本未知" }
        return "当前版本 \(version)"
    }

    @MainActor
    private func checkForUpdates() async {
        guard let version, !isChecking else { return }
        isChecking = true
        status = nil
        checkError = nil
        defer { isChecking = false }

        do {
            status = try await NexusUpdateChecker().check(currentVersion: version)
        } catch {
            checkError = (error as? NexusUpdateError ?? .unavailable).localizedDescription
        }
    }
}
