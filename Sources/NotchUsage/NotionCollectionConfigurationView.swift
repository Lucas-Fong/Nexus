import SwiftUI
import NotchUsageCore

struct NotionCollectionConfigurationView: View {
    private let store: any NotionCollectionConfigurationStoring
    private let authorizer: any NotionCLIAuthorizing
    private let dataSourceDiscoverer: any NotionDataSourceDiscovering
    private let onConfigurationChanged: () -> Void
    @State private var presentation: NotionCollectionConfigurationPresentation
    @State private var statusMessage = ""
    @State private var isAuthorizing = false
    @State private var isLoadingDataSources = false
    @State private var dataSources: [NotionDataSourceChoice] = []
    @State private var picGoToken = ""
    @State private var picGoRepository = ""
    @State private var picGoBranch = "main"
    @State private var picGoDirectory = "images"
    @State private var picGoCustomURL = ""

    init(
        store: any NotionCollectionConfigurationStoring,
        authorizer: any NotionCLIAuthorizing = NotionCLIAuthorizer(),
        dataSourceDiscoverer: any NotionDataSourceDiscovering = NotionDataSourceDiscoverer(),
        onConfigurationChanged: @escaping () -> Void = {}
    ) {
        self.store = store
        self.authorizer = authorizer
        self.dataSourceDiscoverer = dataSourceDiscoverer
        self.onConfigurationChanged = onConfigurationChanged
        let initial = NotionCollectionConfigurationPresentation(store: store)
        _presentation = State(initialValue: initial)
        _picGoToken = State(initialValue: initial.picGo.token)
        _picGoRepository = State(initialValue: initial.picGo.repository)
        _picGoBranch = State(initialValue: initial.picGo.branch.isEmpty ? "main" : initial.picGo.branch)
        _picGoDirectory = State(initialValue: initial.picGo.directory.isEmpty ? "images" : initial.picGo.directory)
        _picGoCustomURL = State(initialValue: initial.picGo.customURL)
    }

    var body: some View {
        GroupBox("网页收藏") {
            VStack(alignment: .leading, spacing: 13) {
                Text("Nexus 会提取网页正文，将图片按原顺序转存到 PicGo，再将内容写入所选 Notion 数据源。")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                notionAuthorizationSection
                notionTargetSection
                advancedNotionTargetSection
                picGoSection

                HStack(spacing: 12) {
                    Text(statusMessage.isEmpty ? presentation.saveReadinessMessage : statusMessage)
                        .font(.caption)
                        .foregroundStyle(statusMessage.contains("已保存") || statusMessage.contains("已授权") ? .green : .secondary)
                    Spacer()
                    Button("清除 Notion 配置", role: .destructive) {
                        do {
                            try store.clear()
                            presentation = NotionCollectionConfigurationPresentation(store: store)
                            picGoToken = ""
                            picGoRepository = ""
                            picGoBranch = "main"
                            picGoDirectory = "images"
                            picGoCustomURL = ""
                            statusMessage = "已清除 Nexus 中的 Notion 配置。"
                            onConfigurationChanged()
                        } catch {
                            statusMessage = "无法清除本机配置。"
                        }
                    }
                    .disabled(!presentation.isConfigured)
                    Button("保存配置") { save() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onDisappear { presentation.token = "" }
    }

    private var notionAuthorizationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notion 授权").font(.subheadline.weight(.medium))
                    Text(presentation.tokenStatus)
                        .font(.caption)
                        .foregroundStyle(presentation.hasAuthorization ? .green : .secondary)
                }
                Spacer()
                Button(isAuthorizing ? "正在打开 Notion…" : (presentation.hasAuthorization ? "重新授权" : "授权 Notion")) {
                    authorizeNotion()
                }
                .disabled(isAuthorizing)
            }
            Text("将打开 Notion 官方登录页面；授权凭据由本机 Notion CLI 获取，Nexus 不要求你粘贴 Token。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var advancedNotionTargetSection: some View {
        DisclosureGroup("高级：收藏位置与字段") {
            VStack(alignment: .leading, spacing: 10) {
                field("手动数据源 ID（仅在列表找不到时）", placeholder: "粘贴 Notion 数据源链接或 UUID", text: $presentation.dataSourceID)
                field("标题属性", placeholder: "Name", text: $presentation.titleProperty)
                field("链接属性", placeholder: "原链接", text: $presentation.linkProperty)
                field("原链接属性（可选）", placeholder: "原链接", text: $presentation.originalLinkProperty)
            }
            .padding(.top, 6)
        }
    }

    private var notionTargetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notion 收藏位置").font(.subheadline.weight(.medium))
                    Text(presentation.dataSourceID.isEmpty ? "尚未选择" : "已选择，字段会自动同步")
                        .font(.caption)
                        .foregroundStyle(presentation.dataSourceID.isEmpty ? Color.secondary : Color.green)
                }
                Spacer()
                Button(isLoadingDataSources ? "正在读取…" : "选择收藏位置") {
                    loadNotionDataSources()
                }
                .disabled(!presentation.hasAuthorization || isLoadingDataSources)
            }
            if dataSources.isEmpty {
                Text("点击后会读取已授权给 Notion CLI 的数据源；不需要粘贴数据源 ID。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker(
                    "收藏位置",
                    selection: Binding(
                        get: { presentation.dataSourceID },
                        set: { selectDataSource(id: $0) }
                    )
                ) {
                    Text("请选择数据源").tag("")
                    ForEach(dataSources) { source in
                        Text(source.title).tag(source.dataSourceID)
                    }
                }
                .pickerStyle(.menu)
            }
        }
    }

    private var picGoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PicGo 图床").font(.subheadline.weight(.medium))
            Text("直接填写 GitHub 图床信息；信息保存在 Nexus 本机私有配置，上传期间会额外生成临时 PicGo 配置并在完成后清理。")
                .font(.caption)
                .foregroundStyle(.secondary)
            field("GitHub Token", placeholder: "GitHub fine-grained Token", secure: true, text: $picGoToken)
            field("GitHub 仓库", placeholder: "owner/repository", text: $picGoRepository)
            HStack(spacing: 12) {
                field("GitHub 分支", placeholder: "main", text: $picGoBranch)
                field("图片目录", placeholder: "images", text: $picGoDirectory)
            }
            field("自定义图片地址（可选）", placeholder: "https://cdn.example.com", text: $picGoCustomURL)
        }
    }

    @ViewBuilder
    private func field(_ label: String, placeholder: String, secure: Bool = false, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline.weight(.medium))
            if secure {
                TokenSecureField(text: text, placeholder: placeholder).frame(height: 26)
            } else {
                TextField(placeholder, text: text)
            }
        }
    }

    private func save() {
        let storedToken = (try? store.load())?.token ?? ""
        let configuration = currentConfiguration(token: presentation.token.isEmpty ? storedToken : presentation.token)
        guard configuration.isPersistable else {
            statusMessage = presentation.saveReadinessMessage
            return
        }
        do {
            try store.save(configuration)
            presentation = NotionCollectionConfigurationPresentation(store: store)
            statusMessage = configuration.isReady
                ? "已保存到 Nexus 本机配置。"
                : "已保存；\(readinessMessage(for: configuration))"
            onConfigurationChanged()
        } catch {
            statusMessage = "无法保存本机配置，请检查输入和应用权限。"
        }
    }

    private func authorizeNotion() {
        isAuthorizing = true
        statusMessage = "正在打开 Notion 授权页面…"
        Task {
            do {
                presentation.token = try await authorizer.authorize()
                statusMessage = "Notion 已授权，点击保存配置。"
            } catch {
                statusMessage = "Notion 授权未完成；请完成浏览器登录后重试。"
            }
            isAuthorizing = false
        }
    }

    private func loadNotionDataSources() {
        let accessToken = presentation.token.isEmpty ? ((try? store.load())?.token ?? "") : presentation.token
        guard !accessToken.isEmpty else {
            statusMessage = "请先授权 Notion。"
            return
        }
        isLoadingDataSources = true
        statusMessage = "正在读取 Notion 数据源…"
        Task {
            do {
                let loaded = try await dataSourceDiscoverer.discover(accessToken: accessToken)
                dataSources = loaded
                if let current = loaded.first(where: { $0.dataSourceID == presentation.dataSourceID }) {
                    apply(current)
                    statusMessage = "已识别当前收藏位置并同步字段，点击保存配置。"
                } else if presentation.dataSourceID.isEmpty,
                          let defaultCollection = loaded.first(where: { $0.title == "收藏笔记" }) {
                    apply(defaultCollection)
                    statusMessage = "已选择“收藏笔记”并同步字段，点击保存配置。"
                } else if loaded.isEmpty {
                    statusMessage = "未找到包含标题和链接字段的 Notion 数据源。"
                } else {
                    statusMessage = "已读取 \(loaded.count) 个可用数据源，请选择收藏位置。"
                }
            } catch let error as NotionDataSourceDiscoveryError {
                statusMessage = dataSourceDiscoveryMessage(for: error)
            } catch {
                statusMessage = "暂时无法读取 Notion 数据源，请稍后重试。"
            }
            isLoadingDataSources = false
        }
    }

    private func selectDataSource(id: String) {
        guard let selected = dataSources.first(where: { $0.dataSourceID == id }) else {
            presentation.dataSourceID = id
            return
        }
        apply(selected)
        statusMessage = "已选择 \(selected.title)，字段已自动同步；点击保存配置。"
    }

    private func apply(_ source: NotionDataSourceChoice) {
        presentation.dataSourceID = source.dataSourceID
        presentation.titleProperty = source.titleProperty
        presentation.linkProperty = source.linkProperty
        presentation.originalLinkProperty = source.originalLinkProperty
    }

    private func dataSourceDiscoveryMessage(for error: NotionDataSourceDiscoveryError) -> String {
        switch error {
        case .missingAuthorization, .unauthorized:
            "Notion 授权已失效，请重新授权。"
        case .forbidden:
            "当前 Notion 授权没有读取数据源的权限。"
        case .rateLimited:
            "Notion 请求过于频繁，请稍后重试。"
        case .requestFailed, .invalidResponse, .transportFailed:
            "暂时无法读取 Notion 数据源，请稍后重试。"
        }
    }

    private func currentConfiguration(token: String) -> NotionCollectionConfiguration {
        NotionCollectionConfiguration(
            token: token,
            dataSourceID: presentation.dataSourceID,
            titleProperty: presentation.titleProperty,
            linkProperty: presentation.linkProperty,
            originalLinkProperty: presentation.originalLinkProperty,
            picGo: .init(
                token: picGoToken,
                repository: picGoRepository,
                branch: picGoBranch,
                directory: picGoDirectory,
                customURL: picGoCustomURL
            )
        )
    }

    private func readinessMessage(for configuration: NotionCollectionConfiguration) -> String {
        guard !configuration.token.isEmpty else { return "请先授权 Notion。" }
        guard configuration.hasNotionTarget else { return "请补充 Notion 收藏位置。" }
        guard configuration.picGo.isValid else { return "请补充 PicGo 图床信息。" }
        return "配置已完整，可以保存。"
    }
}
