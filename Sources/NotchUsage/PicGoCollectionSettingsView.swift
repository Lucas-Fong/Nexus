import SwiftUI
import NotchUsageCore

struct PicGoCollectionSettingsView: View {
    let store: FilePicGoCollectionConfigurationStore
    @State private var summary = WebCollectionOptionSummary(picGo: .disabled)
    @State private var showsSettings = false

    var body: some View {
        SettingsDetailRow(symbol: "photo.on.rectangle", title: "PicGo 图床", detail: summary.detail,
                          status: summary.status, active: summary.active) {
            showsSettings = true
        }
        .onAppear(perform: refresh)
        .sheet(isPresented: $showsSettings, onDismiss: refresh) {
            PicGoSettingsEditor(store: store)
        }
    }

    private func refresh() {
        summary = WebCollectionOptionSummary(picGo: try? store.load())
    }
}

private struct PicGoSettingsEditor: View {
    @Environment(\.dismiss) private var dismiss
    let store: FilePicGoCollectionConfigurationStore
    @State private var stored = PicGoCollectionConfiguration.disabled
    @State private var isEnabled = false
    @State private var token = ""
    @State private var repository = ""
    @State private var branch = "main"
    @State private var directory = "images"
    @State private var customURL = ""
    @State private var message = ""
    @State private var isLoadFailed = false
    @State private var showsGitHubSettings = false
    @State private var confirmsClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("PicGo 图床").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $isEnabled) {
                    Text("收藏时使用 PicGo 转存图片").frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .onChange(of: isEnabled) { _ in
                    if isEnabled != stored.isEnabled { message = "" }
                }
                Text("收藏到 Notion 时生效。关闭后，正文图片使用原图链接，Canvas 报告保存为原网页链接。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup("GitHub 图床配置", isExpanded: $showsGitHubSettings) {
                VStack(alignment: .leading, spacing: 10) {
                    field("GitHub Token") {
                        TokenSecureField(
                            text: $token,
                            placeholder: stored.github.token.isEmpty ? "输入 GitHub Token" : "已保存，留空沿用"
                        )
                        .frame(height: 26)
                    }
                    field("GitHub 仓库") { TextField("owner/repository", text: $repository) }
                    HStack(spacing: 12) {
                        field("GitHub 分支") { TextField("main", text: $branch) }
                        field("图片目录") { TextField("images", text: $directory) }
                    }
                    field("自定义图片地址（可选）") { TextField("https://cdn.example.com", text: $customURL) }
                }
                .padding(.top, 6)
            }
            Text(message.isEmpty ? switchStatus : message)
                .font(.callout)
                .foregroundStyle(message.isEmpty ? Color.secondary : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("清除 PicGo 配置", role: .destructive) { confirmsClear = true }
                    .disabled(!stored.github.hasInput && !stored.isEnabled && !isLoadFailed)
                Spacer()
                Button("保存 PicGo 配置", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear(perform: load)
        .onDisappear { token = "" }
        .alert("清除 PicGo 配置？", isPresented: $confirmsClear) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive, action: clear)
        } message: {
            Text("将关闭图片转存，并移除本机保存的 GitHub Token 和图床设置。已上传的图片不受影响。")
        }
    }

    private var switchStatus: String {
        guard isEnabled == stored.isEnabled else { return "保存后生效。" }
        return stored.isEnabled ? "转存已开启" : "转存已关闭"
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline.weight(.medium))
            content()
        }
    }

    private func apply(_ configuration: PicGoCollectionConfiguration) {
        stored = configuration
        isEnabled = configuration.isEnabled
        token = ""
        repository = configuration.github.repository
        branch = configuration.github.hasInput ? configuration.github.branch : "main"
        directory = configuration.github.hasInput ? configuration.github.directory : "images"
        customURL = configuration.github.customURL
        isLoadFailed = false
    }

    private func load() {
        do {
            apply(try store.load())
        } catch {
            isLoadFailed = true
            message = "无法读取 PicGo 配置。"
        }
    }

    private func save() {
        let github = PicGoGitHubConfiguration(
            token: token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? stored.github.token : token,
            repository: repository,
            branch: branch,
            directory: directory,
            customURL: customURL
        )
        let configuration = PicGoCollectionConfiguration(isEnabled: isEnabled, github: github)
        do {
            try store.save(configuration)
            dismiss()
        } catch PicGoGitHubConfigurationError.invalidConfiguration {
            showsGitHubSettings = true
            message = "开启转存前，请填写有效的 GitHub 图床信息。"
        } catch {
            message = "无法保存 PicGo 配置。"
        }
    }

    private func clear() {
        do {
            try store.clear()
            dismiss()
        } catch {
            message = "无法清除 PicGo 配置。"
        }
    }
}
