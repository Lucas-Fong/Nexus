import AppKit
import NotchUsageCore
import SwiftUI

struct DSHChatSettingsView: View {
    @ObservedObject var model: DSHChatModel
    @Binding var showsComposer: Bool
    @State private var executablePath = ""
    @State private var workingDirectory = ""
    @State private var apiKey = ""
    @State private var saveError: String?

    private static let keyFile = NexusStorageLocation.directory(
        in: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
    ).appendingPathComponent("DSH/api-key").path

    private var draftConfiguration: DSHConfiguration {
        var configuration = model.configuration
        configuration.executablePath = normalizedPath(executablePath)
        configuration.workingDirectory = normalizedPath(workingDirectory)
        return configuration
    }

    private var hasChanges: Bool { draftConfiguration != model.configuration || !apiKey.isEmpty }

    var body: some View {
        GroupBox("DeepSeek Harness") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("DSH 本地连接").font(.headline)
                    Spacer()
                    Button("测试连接", action: model.testConnection)
                        .buttonStyle(.borderedProminent)
                        .disabled(hasChanges || model.isTesting || model.configuration.resolvedExecutable == nil)
                }
                Label {
                    Text(model.connectionDetail)
                        .textSelection(.enabled)
                } icon: {
                    Circle()
                        .fill(model.connectionState.color)
                        .frame(width: 7, height: 7)
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Divider()
                Toggle("在弹出工作台显示 DSH", isOn: $showsComposer)
                Text("工作台按「显示」中的顺序呈现最多三个 AI。开启 DSH 会将它移入可见的三个入口。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()

                TextField("CLI 路径", text: $executablePath, prompt: Text("留空自动查找"))
                    .textFieldStyle(.roundedBorder)
                if executablePath.isEmpty, let located = draftConfiguration.resolvedExecutable {
                    Text(located)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                HStack {
                    TextField("工作目录", text: $workingDirectory, prompt: Text("留空跟随 DSH 默认工作区"))
                        .textFieldStyle(.roundedBorder)
                    Button("选择目录…", action: chooseDirectory)
                }

                SecureField("API Key", text: $apiKey, prompt: Text("可选，默认使用 Harness 官方 API 通道的凭证"))
                    .textFieldStyle(.roundedBorder)
                if !model.configuration.apiKeyFile.isEmpty {
                    Button("改用 Harness 凭证", action: clearLocalKey)
                }
                if let saveError {
                    Text(saveError).font(.caption).foregroundStyle(.red)
                }

                Button("保存", action: save)
                    .disabled(!hasChanges || model.isTesting)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onAppear {
            executablePath = model.configuration.executablePath
            workingDirectory = model.configuration.workingDirectory
        }
    }

    private func normalizedPath(_ path: String) -> String {
        (path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: draftConfiguration.resolvedWorkingDirectory)
        if panel.runModal() == .OK, let url = panel.url { workingDirectory = url.path }
    }

    private func save() {
        var configuration = draftConfiguration
        var isDirectory: ObjCBool = false
        let directoryExists = FileManager.default.fileExists(atPath: configuration.workingDirectory, isDirectory: &isDirectory)
        if !configuration.workingDirectory.isEmpty, !directoryExists || !isDirectory.boolValue {
            saveError = "请选择存在的工作目录。"
            return
        }
        do {
            if !apiKey.isEmpty {
                configuration.apiKeyFile = Self.keyFile
                try configuration.saveAPIKey(apiKey)
                apiKey = ""
            }
            model.save(configuration)
            saveError = nil
        } catch {
            saveError = "无法保存 API Key。\(error.localizedDescription)"
        }
    }

    private func clearLocalKey() {
        var configuration = model.configuration
        do {
            if configuration.apiKeyFile == Self.keyFile, FileManager.default.fileExists(atPath: Self.keyFile) {
                try FileManager.default.removeItem(atPath: Self.keyFile)
            }
            configuration.apiKeyFile = ""
            model.save(configuration)
            apiKey = ""
            saveError = nil
        } catch {
            saveError = "无法移除 Nexus 保存的 API Key。\(error.localizedDescription)"
        }
    }
}
