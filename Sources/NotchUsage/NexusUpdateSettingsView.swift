import NotchUsageCore
import SwiftUI

struct NexusUpdateSettingsView: View {
    @State private var status: NexusUpdateStatus?
    @State private var checkError: String?
    @State private var isChecking = false

    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

    var body: some View {
        GroupBox("版本与更新") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(versionText)
                        .font(.body.weight(.semibold))
                    Spacer()
                    Button("检查更新") {
                        Task { await checkForUpdates() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isChecking || version == nil)
                }
                if isChecking {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在检查更新…")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                } else if let status {
                    switch status {
                    case .upToDate:
                        Label("当前已是最新版本", systemImage: "checkmark.circle")
                            .font(.callout)
                    case let .updateAvailable(version, page, hasDownload):
                        Text(hasDownload ? "发现新版本 \(version)" : "发现新版本 \(version)，暂未找到安装包。")
                            .font(.callout)
                        Link(hasDownload ? "前往下载…" : "查看版本…", destination: page)
                    }
                } else if let checkError {
                    Label(checkError, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private var versionText: String {
        guard let version else { return "当前版本未知" }
        guard let build else { return "当前版本 \(version)" }
        return "当前版本 \(version)（构建 \(build)）"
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
