import SwiftUI
import NotchUsageCore

struct PicGoCollectionSettingsView: View {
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

    var body: some View {
        GroupBox("PicGo 图床") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("收藏时使用 PicGo 转存图片", isOn: $isEnabled)
                    .toggleStyle(.switch)
                    .onChange(of: isEnabled) { _ in
                        if isEnabled != stored.isEnabled { message = "" }
                    }
                Text("收藏到 Notion 时生效。关闭后，正文图片使用原图链接，Canvas 报告保存为原网页链接。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                HStack(spacing: 12) {
                    Text(message.isEmpty ? switchStatus : message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("清除 PicGo 配置", role: .destructive, action: clear)
                        .disabled(!stored.github.hasInput && !stored.isEnabled && !isLoadFailed)
                    Button("保存 PicGo 配置", action: save)
                        .buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onAppear(perform: load)
        .onDisappear { token = "" }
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
            apply(configuration)
            message = isEnabled ? "已保存，转存已开启。" : "已保存，转存已关闭。"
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
            apply(.disabled)
            message = "已清除 PicGo 配置。"
        } catch {
            message = "无法清除 PicGo 配置。"
        }
    }
}
