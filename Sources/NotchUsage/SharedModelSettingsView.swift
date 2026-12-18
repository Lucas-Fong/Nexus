import NotchUsageCore
import SwiftUI

@MainActor
struct SharedModelSettingsView: View {
    @Environment(\.workspaceAccent) private var accent
    let onConfigurationChanged: () -> Void

    private let store = SharedModelConfigurationStore()
    @State private var savedConfiguration: SharedModelConfiguration?
    @State private var provider: SharedModelProvider = .deepSeek
    @State private var baseURL = ""
    @State private var model = ""
    @State private var catalogConnection: SharedModelConnection?
    @State private var catalog: [SharedModelCatalogEntry] = []
    @State private var apiKey = ""
    @State private var status: String?
    @State private var statusIsError = false
    @State private var confirmsRemoval = false
    @State private var requestTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(savedConfiguration?.model ?? "尚未配置基础模型")
                        .font(.headline)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(savedConfiguration.map { "\($0.provider.title) · 已保存" } ?? "选择服务后，获取可用模型并保存。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if savedConfiguration != nil {
                    Button("清除配置", role: .destructive) { confirmsRemoval = true }
                        .disabled(requestTask != nil)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    field("服务") {
                        Picker("服务", selection: $provider) {
                            ForEach(SharedModelProvider.allCases) { provider in
                                Text(provider.title).tag(provider)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .onChange(of: provider) { selection in selectProvider(selection) }
                    }

                    if provider == .custom {
                        field("API 地址") {
                            TextField("例如 http://localhost:11434/v1", text: $baseURL)
                                .accessibilityLabel("API 地址")
                        }
                    }
                    field("Key / Token") {
                        TokenSecureField(text: $apiKey, placeholder: keyPlaceholder, isEnabled: requestTask == nil)
                            .accessibilityLabel("Key / Token")
                    }
                    field("模型") {
                        Picker("模型", selection: selectedModelBinding) {
                            Text(availableModels.isEmpty ? "请先获取模型" : "请选择模型").tag("")
                            ForEach(availableModels) { entry in
                                Text(entry.title).tag(entry.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .disabled(availableModels.isEmpty)
                        Button("获取模型", action: fetchModels)
                    }
                }
                .disabled(requestTask != nil)

                HStack(spacing: 10) {
                    Button("保存", action: save)
                        .buttonStyle(.borderedProminent)
                        .disabled(selectedModel == nil)
                    Button("测试连接", action: test)
                        .disabled(selectedModel == nil)
                        .help("发送一条简短消息，可能消耗模型额度。")
                    Spacer()
                    if requestTask != nil {
                        ProgressView().controlSize(.small)
                    }
                }
                .disabled(requestTask != nil)

                Text(status ?? idleStatus)
                    .font(.caption)
                    .foregroundStyle(status != nil && statusIsError ? Color.orange : Color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 6) {
                Label("待办识别", systemImage: "checklist")
                    .font(.headline)
                Text("Nexus 会将拖入或粘贴的文字发给基础模型，识别出待办后添加到滴答清单。对于图片，只发送在本机提取的文字。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert("清除基础模型配置？", isPresented: $confirmsRemoval) {
            Button("取消", role: .cancel) {}
            Button("清除配置", role: .destructive, action: clearConfiguration)
        } message: {
            Text("将移除保存在本机的模型设置和凭证。重新配置前无法识别待办。")
        }
        .onAppear { apply(store.load()) }
        .onChange(of: apiKey) { _ in status = nil }
        .onChange(of: baseURL) { _ in status = nil }
        .onDisappear {
            requestTask?.cancel()
            requestTask = nil
            apiKey = ""
            catalogConnection = nil
            catalog = []
            status = nil
        }
    }

    private var availableModels: [SharedModelCatalogEntry] {
        guard let connection = try? connectionDraft() else { return [] }
        if connection == catalogConnection { return catalog }
        if let savedConfiguration, connection == savedConfiguration.connection {
            return [.init(id: savedConfiguration.model)]
        }
        return []
    }

    private var selectedModel: String? {
        availableModels.contains { $0.id == model } ? model : nil
    }

    private var selectedModelBinding: Binding<String> {
        Binding(get: { selectedModel ?? "" }, set: {
            model = $0
            status = nil
        })
    }

    private var idleStatus: String {
        if let savedConfiguration, (try? configurationDraft()) == savedConfiguration {
            return "待办识别将使用已保存的模型。"
        }
        if selectedModel != nil { return "保存后，待办识别将使用新模型。" }
        return availableModels.isEmpty ? "点击「获取模型」读取服务商的模型列表。" : "请从列表选择模型。"
    }

    private var keyPlaceholder: String {
        if let savedConfiguration, savedConfiguration.apiKey != nil,
           (try? connectionDraft())?.endpoint == savedConfiguration.endpoint {
            return "同一接口留空可继续使用已保存的 Key"
        }
        return provider == .custom ? "由服务商提供，无需鉴权可留空" : "输入该服务的 API Key"
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .frame(width: 82, alignment: .leading)
            content().textFieldStyle(.roundedBorder)
        }
    }

    private func selectProvider(_ selection: SharedModelProvider) {
        apiKey = ""
        status = nil
        statusIsError = false
        if selection == savedConfiguration?.provider {
            baseURL = savedConfiguration?.baseURL ?? ""
            model = savedConfiguration?.model ?? ""
        } else {
            baseURL = ""
            model = ""
        }
    }

    private func apply(_ configuration: SharedModelConfiguration?) {
        savedConfiguration = configuration
        provider = configuration?.provider ?? .deepSeek
        model = configuration?.model ?? ""
        baseURL = configuration?.baseURL ?? ""
        apiKey = ""
        status = nil
        statusIsError = false
    }

    private func connectionDraft() throws -> SharedModelConnection {
        try SharedModelConnection(
            provider: provider, baseURL: baseURL, apiKey: apiKey, reusing: savedConfiguration?.connection
        )
    }

    private func configurationDraft() throws -> SharedModelConfiguration {
        let connection = try connectionDraft()
        guard let selectedModel else { throw SharedModelError.missingModel }
        return try SharedModelConfiguration(connection: connection, model: selectedModel)
    }

    private func fetchModels() {
        do {
            let connection = try connectionDraft()
            let previousSelection = selectedModel
            status = "正在获取模型…"
            statusIsError = false
            requestTask = Task { @MainActor in
                do {
                    let models = try await SharedModelClient().listModels(connection: connection)
                    guard !Task.isCancelled else { return }
                    catalogConnection = connection
                    catalog = models
                    model = models.first { $0.id == previousSelection }?.id ?? ""
                    status = models.isEmpty ? "服务商没有返回可选模型。" : "已获取 \(models.count) 个模型。"
                } catch {
                    guard !Task.isCancelled else { return }
                    showError(error, fallback: "获取模型失败。")
                }
                requestTask = nil
            }
        } catch {
            showError(error, fallback: "无法获取模型列表。")
        }
    }

    private func save() {
        do {
            let configuration = try configurationDraft()
            try store.save(configuration)
            apply(configuration)
            onConfigurationChanged()
        } catch {
            showError(error, fallback: "无法保存模型配置。")
        }
    }

    private func clearConfiguration() {
        do {
            try store.remove()
            catalogConnection = nil
            catalog = []
            apply(nil)
            onConfigurationChanged()
        } catch {
            showError(error, fallback: "无法清除模型配置。")
        }
    }

    private func test() {
        do {
            let configuration = try configurationDraft()
            status = "正在测试…"
            statusIsError = false
            requestTask = Task { @MainActor in
                do {
                    _ = try await SharedModelClient().complete(
                        configuration: configuration,
                        prompt: "请只回复 OK。",
                        maxTokens: 256
                    )
                    guard !Task.isCancelled else { return }
                    status = "连接成功，模型已回复。"
                } catch {
                    guard !Task.isCancelled else { return }
                    showError(error, fallback: "模型连接测试失败。")
                }
                requestTask = nil
            }
        } catch {
            showError(error, fallback: "无法测试模型配置。")
        }
    }

    private func showError(_ error: any Error, fallback: String) {
        status = (error as? SharedModelError)?.errorDescription ?? fallback
        statusIsError = true
    }
}
