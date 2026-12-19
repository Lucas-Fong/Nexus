import AppKit
import NotchUsageCore
import SwiftUI

struct DSHChatSettingsView: View {
    @ObservedObject var model: DSHChatModel
    let displayDetail: String?
    @Binding var showsComposer: Bool
    @State private var editing: DSHSetting?

    var body: some View {
        let configuration = model.configuration
        AIPlatformSettings(
            title: "在工作台显示 DSH", displayDetail: displayDetail,
            isDisplayed: $showsComposer, connection: model.connectionCheck.summary
        ) {
            Button("测试连接", action: model.testConnection)
                .buttonStyle(.borderedProminent)
                .disabled(model.isTesting)
                .help("通过 DSH 发送一条测试消息，检查模型能否回复。")
        } options: {
            SettingsListGroup(title: "运行设置") {
                SettingsDetailRow(
                    symbol: "terminal", title: DSHSetting.executable.rawValue,
                    detail: configuration.executablePath.isEmpty
                        ? (model.resolvedExecutable ?? "自动查找本机 dsh 命令") : configuration.executablePath,
                    status: configuration.executablePath.isEmpty ? "自动" : "自定义"
                ) { editing = .executable }
                .truncationMode(.middle)
                SettingsRowDivider()
                SettingsDetailRow(
                    symbol: "folder", title: DSHSetting.directory.rawValue,
                    detail: configuration.workingDirectory.isEmpty
                        ? "跟随 DSH 默认工作区" : configuration.workingDirectory,
                    status: configuration.workingDirectory.isEmpty ? "默认" : "自定义"
                ) { editing = .directory }
                .truncationMode(.middle)
                SettingsRowDivider()
                SettingsDetailRow(
                    symbol: "key", title: DSHSetting.credential.rawValue,
                    detail: configuration.credentialSummary,
                    status: configuration.apiKeyFile.isEmpty ? "Harness" : "本机文件"
                ) { editing = .credential }
            }
        }
        .sheet(item: $editing) { field in
            DSHSettingEditor(model: model, field: field)
        }
    }
}

private struct DSHSettingEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: DSHChatModel
    let field: DSHSetting
    @State private var value: String
    @State private var saveError: String?
    @State private var confirmsRemoval = false

    private static let keyFile = NexusEdition.current.dataDirectory(
        in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    ).appendingPathComponent("DSH/api-key").path

    init(model: DSHChatModel, field: DSHSetting) {
        self.model = model
        self.field = field
        _value = State(initialValue: field.initialValue(in: model.configuration))
    }

    private var draftConfiguration: DSHConfiguration {
        field.draft(in: model.configuration, input: value, localKeyFile: Self.keyFile)
    }

    private var hasChanges: Bool {
        field == .credential ? !value.isEmpty : draftConfiguration != model.configuration
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(field.rawValue).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if hasChanges {
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("保存", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.isTesting)
                } else {
                    Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
            editor
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.isTesting {
                Text("连接测试结束后可以保存设置。").font(.callout).foregroundStyle(.secondary)
            } else if draftConfiguration != model.configuration {
                Text("保存这项更改会重置当前 DSH 对话。").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(22)
        .frame(width: 460)
        .onExitCommand { dismiss() }
        .onChange(of: value) { _ in saveError = nil }
        .alert("改用 Harness 凭证？", isPresented: $confirmsRemoval) {
            Button("取消", role: .cancel) {}
            Button("改用 Harness 凭证", role: .destructive, action: clearLocalKey)
        } message: {
            Text(model.configuration.apiKeyFile == Self.keyFile
                ? "将删除 Nexus 保存的 API Key，并重置当前 DSH 对话。"
                : "将停止使用指定的 API Key 文件并重置当前 DSH 对话。原文件会保留。")
        }
    }

    @ViewBuilder
    private var editor: some View {
        switch field {
        case .executable:
            Text("留空时自动查找本机 dsh 命令。").font(.callout).foregroundStyle(.secondary)
            TextField("CLI 路径", text: $value, prompt: Text("自动查找"))
                .textFieldStyle(.roundedBorder)
            if value.isEmpty, model.configuration.executablePath.isEmpty, let located = model.resolvedExecutable {
                Text(located).font(.callout.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled).lineLimit(3).truncationMode(.middle).help(located)
            }
        case .directory:
            Text("留空时使用 DSH 默认工作区。").font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("工作目录", text: $value, prompt: Text("跟随 DSH 默认工作区"))
                    .textFieldStyle(.roundedBorder)
                Button("选择目录…", action: chooseDirectory)
            }
        case .credential:
            Text(model.configuration.credentialSummary).font(.callout).foregroundStyle(.secondary)
            SecureField("API Key", text: $value, prompt: Text("输入新的 DeepSeek API Key"))
                .textFieldStyle(.roundedBorder)
            if !model.configuration.apiKeyFile.isEmpty {
                Button("改用 Harness 凭证") { confirmsRemoval = true }
                    .disabled(model.isTesting || hasChanges)
            }
        }
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: draftConfiguration.resolvedWorkingDirectory)
        if panel.runModal() == .OK, let url = panel.url { value = url.path }
    }

    private func save() {
        guard hasChanges, !model.isTesting else { return }
        let configuration = draftConfiguration
        if field == .directory, !configuration.workingDirectory.isEmpty {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: configuration.workingDirectory, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                saveError = "请选择存在的工作目录。"
                return
            }
        }
        do {
            if field == .credential {
                try configuration.saveAPIKey(value)
                value = ""
            }
            model.save(configuration)
            dismiss()
        } catch {
            saveError = "无法保存 API Key。\(error.localizedDescription)"
        }
    }

    private func clearLocalKey() {
        guard !model.isTesting else { return }
        var configuration = model.configuration
        do {
            if configuration.apiKeyFile == Self.keyFile, FileManager.default.fileExists(atPath: Self.keyFile) {
                try FileManager.default.removeItem(atPath: Self.keyFile)
            }
            configuration.apiKeyFile = ""
            model.save(configuration)
            dismiss()
        } catch {
            saveError = "无法移除 Nexus 保存的 API Key。\(error.localizedDescription)"
        }
    }
}
