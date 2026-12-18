import AppKit
import NotchUsageCore
import SwiftUI

@MainActor
struct NexusUpdateSettingsView: View {
    @ObservedObject private var model = NexusBetaUpdateModel.shared
    private let edition = NexusEdition.current

    private var versionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return "当前版本 \(model.installed?.text ?? version ?? "未知")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsPrimaryControl(title: edition.displayName, detail: versionText) {
                if edition == .local {
                    Text("由本地流水线更新").foregroundStyle(.secondary)
                    if Bundle.main.infoDictionary?["NexusEdition"] as? String == edition.rawValue {
                        Button("关于…") {
                            NSApp.orderFrontStandardAboutPanel(options: [.applicationName: edition.displayName])
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    Button("检查更新") { Task { await model.check() } }
                        .buttonStyle(.bordered)
                        .disabled(model.busy || model.installed == nil)
                }
            }
            if edition == .beta {
                switch model.state {
                case .idle:
                    if model.installed == nil {
                        Label(NexusUpdateError.invalidVersion.localizedDescription, systemImage: "exclamationmark.circle")
                    }
                case .checking:
                    ProgressView("正在检查内测更新…").controlSize(.small)
                case .upToDate:
                    Label("当前已是最新内测版", systemImage: "checkmark.circle")
                case .installing:
                    ProgressView("正在下载、校验并安装内测版…").controlSize(.small)
                case let .available(update):
                    HStack(spacing: 12) {
                        Text("发现内测版 \(update.version.text)")
                        Spacer()
                        Link("发布说明", destination: update.page)
                        Button("安装更新") { model.confirmsInstall = true }
                            .buttonStyle(.borderedProminent)
                            .alert("安装内测版 \(update.version.text)？", isPresented: $model.confirmsInstall) {
                                Button("取消", role: .cancel) {}
                                Button("安装并重新打开") { Task { await model.install(update) } }
                            } message: {
                                Text("仅替换当前内测版并保留配置。重新打开会中断内测版正在处理的任务，请先完成这些任务。")
                            }
                    }
                }
                if let error = model.error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                }
            }
        }
        .font(.callout)
    }
}

// One operation per application, including when the user leaves and reopens the support page.
@MainActor
final class NexusBetaUpdateModel: ObservableObject {
    static let shared = NexusBetaUpdateModel()
    let installed = NexusBetaVersion(info: Bundle.main.infoDictionary ?? [:])

    enum State {
        case idle, checking, upToDate, installing
        case available(NexusBetaUpdate)
    }

    @Published private(set) var state = State.idle
    @Published var confirmsInstall = false
    @Published private(set) var error: String?
    var busy: Bool {
        switch state {
        case .checking, .installing: true
        default: false
        }
    }

    func check(automatic: Bool = false) async {
        guard NexusEdition.current == .beta, let installed, !busy else { return }
        // Keep an offered update stable while the installation dialog is open.
        guard !confirmsInstall else { return }
        let previous = state
        state = .checking
        error = nil
        do {
            let update = try await NexusUpdateChecker().checkBeta(current: installed)
            state = update.map(State.available) ?? .upToDate
        } catch {
            if case .available = previous { state = previous } else { state = .idle }
            if !automatic {
                self.error = (error as? NexusUpdateError ?? .unavailable).localizedDescription
            }
        }
    }

    func install(_ update: NexusBetaUpdate) async {
        guard case let .available(selected) = state, selected == update else { return }
        state = .installing
        error = nil
        do {
            try await NexusBetaInstaller.install(update) { app in
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                let launched = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
                guard launched.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                      launched.bundleIdentifier == NexusEdition.beta.bundleIdentifier else {
                    throw NexusUpdateError.restartFailed
                }
            }
            NSApp.terminate(nil)
        } catch {
            state = .available(update)
            self.error = (error as? NexusUpdateError ?? .installFailed).localizedDescription
        }
    }
}
