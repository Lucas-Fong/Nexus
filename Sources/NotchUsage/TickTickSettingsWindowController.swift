import AppKit
import SwiftUI
import NotchUsageCore

enum TickTickConnectionTestOutcome: Sendable {
    case connected(DidaMCPConnectionTestResult)
    case failed(String)
}

@MainActor
final class TickTickSettingsWindowController: NSWindowController {
    init(
        projects: [TickTickProject],
        selectedProjectID: String?,
        appearance: WorkspaceAppearance = .system,
        onTestConnection: @escaping (String) async -> TickTickConnectionTestOutcome,
        onSaveAndConnect: @escaping (String, String?) -> Void
    ) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 370),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "配置滴答清单 Open API"
        window.isReleasedWhenClosed = false
        let view = TickTickSettingsView(
            projects: projects.filter(\.isWritable),
            selectedProjectID: selectedProjectID,
            onTestConnection: onTestConnection,
            onSaveAndConnect: onSaveAndConnect,
            onCancel: { [weak window] in window?.close() }
        )
        window.contentView = NSHostingView(rootView: view)
        super.init(window: window)
        WorkspaceAppearanceApplier.apply(appearance, to: window)
    }

    required init?(coder: NSCoder) {
        nil
    }

    func applyAppearance(_ appearance: WorkspaceAppearance) {
        guard let window else { return }
        WorkspaceAppearanceApplier.apply(appearance, to: window)
    }
}

private struct TickTickSettingsView: View {
    @State private var token = ""
    @State private var selectedProjectID: String?
    @State private var validationMessage: String?
    @State private var validationIsError = true
    @State private var isTesting = false

    private let projects: [TickTickProject]
    private let onTestConnection: (String) async -> TickTickConnectionTestOutcome
    private let onSaveAndConnect: (String, String?) -> Void
    private let onCancel: () -> Void

    init(
        projects: [TickTickProject],
        selectedProjectID: String?,
        onTestConnection: @escaping (String) async -> TickTickConnectionTestOutcome,
        onSaveAndConnect: @escaping (String, String?) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _selectedProjectID = State(initialValue: selectedProjectID)
        self.projects = projects
        self.onTestConnection = onTestConnection
        self.onSaveAndConnect = onSaveAndConnect
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("滴答清单 Open API")
                .font(.title3.weight(.semibold))
            Text("在网页版滴答清单依次打开：头像 → 设置 → 账户与安全 → API Token。Token 仅保存到本机应用设置，不会访问钥匙串；每次打开此输入框均为空。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                TokenSecureField(text: $token, placeholder: "滴答清单 Open API Token")
                Button("粘贴", action: pasteToken)
                Button("清空", action: clearToken)
                    .disabled(token.isEmpty)
            }
            Picker("默认清单", selection: $selectedProjectID) {
                Text("自动选择可写清单").tag(String?.none)
                ForEach(projects) { project in
                    Text(project.name).tag(Optional(project.id))
                }
            }
            if let validationMessage {
                Text(validationMessage)
                    .font(.caption)
                    .foregroundStyle(validationIsError ? .red : .green)
            }
            if isTesting {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在测试连接…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("取消") {
                    clearToken()
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                Button("测试连接", action: testConnection)
                    .disabled(isTesting)
                Button("保存并连接", action: saveAndConnect)
                    .buttonStyle(.borderedProminent)
                    .disabled(isTesting)
            }
        }
        .padding(20)
        .frame(width: 440, alignment: .leading)
    }

    private func saveAndConnect() {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else {
            showError("请输入 Open API Token")
            return
        }
        onSaveAndConnect(trimmedToken, selectedProjectID)
    }

    private func pasteToken() {
        guard let pasted = NSPasteboard.general.string(forType: .string) else {
            showError("剪贴板中没有可粘贴的文本")
            return
        }
        token = pasted
        validationMessage = nil
    }

    private func clearToken() {
        token = ""
        validationMessage = nil
    }

    private func testConnection() {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else {
            showError("请输入 Open API Token 后再测试")
            return
        }
        isTesting = true
        validationMessage = nil
        Task {
            let result = await onTestConnection(trimmedToken)
            isTesting = false
            switch result {
            case let .connected(snapshot):
                validationIsError = false
                validationMessage = "连接成功：可读取 \(snapshot.projectCount) 个清单、\(snapshot.taskCount) 项今日/逾期任务"
            case let .failed(message):
                showError(message)
            }
        }
    }

    private func showError(_ message: String) {
        validationIsError = true
        validationMessage = message
    }
}
