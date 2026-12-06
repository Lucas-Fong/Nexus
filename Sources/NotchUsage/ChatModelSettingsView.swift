import NotchUsageCore
import SwiftUI

@MainActor
struct ChatModelSettingsView: View {
    @Binding var showsComposer: Bool
    let onConfigurationChanged: () -> Void

    private let store = ChatModelConfigurationStore()
    @State private var savedConfiguration: ChatModelConfiguration?
    @State private var provider: ChatModelProvider = .deepSeek
    @State private var baseURL = ""
    @State private var model = ""
    @State private var catalogConnection: ChatModelConnection?
    @State private var catalog: [ChatModelCatalogEntry] = []
    @State private var apiKey = ""
    @State private var status: String?
    @State private var statusIsError = false
    @State private var requestTask: Task<Void, Never>?

    var body: some View {
        GroupBox("对话模型") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("在工作台显示对话输入框", isOn: $showsComposer)
                Divider()

                VStack(alignment: .leading, spacing: 10) {
                    Picker("服务", selection: $provider) {
                        ForEach(ChatModelProvider.allCases) { provider in
                            Text(provider.title).tag(provider)
                        }
                    }
                    .pickerStyle(.menu)
                    .onChange(of: provider) { selection in selectProvider(selection) }

                    if provider == .custom {
                        field("API 地址") {
                            TextField("例如 http://localhost:11434/v1", text: $baseURL)
                        }
                    }
                    field("Key / Token") {
                        TokenSecureField(text: $apiKey, placeholder: keyPlaceholder, isEnabled: requestTask == nil)
                    }
                    HStack(spacing: 10) {
                        Picker("模型", selection: Binding(get: { selectedModel ?? "" }, set: { model = $0 })) {
                            Text(availableModels.isEmpty ? "请先获取模型" : "请选择模型").tag("")
                            ForEach(availableModels) { entry in
                                Text(entry.title).tag(entry.id)
                            }
                        }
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
                    if savedConfiguration != nil {
                        Button("清除配置", action: clearConfiguration)
                    }
                    Spacer()
                    if requestTask != nil {
                        ProgressView().controlSize(.small)
                    }
                }
                .disabled(requestTask != nil)

                Text(status ?? idleStatus)
                    .font(.caption)
                    .foregroundStyle(statusIsError ? Color.orange : Color.secondary)

                Divider()
                Text("拖入或粘贴文字与图片时，待办识别会把文字发给当前模型。图片原图在本机处理。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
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

    private var availableModels: [ChatModelCatalogEntry] {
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

    private var idleStatus: String {
        if let savedConfiguration, (try? configurationDraft()) == savedConfiguration {
            return "已保存配置"
        }
        return availableModels.isEmpty ? "点击「获取模型」读取服务商的模型列表。" : "请从列表选择模型。"
    }

    private var keyPlaceholder: String {
        if savedConfiguration?.apiKey != nil {
            return "同一接口留空可继续使用已保存的 Key"
        }
        return provider == .custom ? "由服务商提供，无需鉴权可留空" : "输入该服务的 API Key"
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .frame(width: 82, alignment: .leading)
                .font(.subheadline)
            content().textFieldStyle(.roundedBorder)
                .accessibilityLabel(title)
        }
    }

    private func selectProvider(_ selection: ChatModelProvider) {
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

    private func apply(_ configuration: ChatModelConfiguration?) {
        savedConfiguration = configuration
        provider = configuration?.provider ?? .deepSeek
        model = configuration?.model ?? ""
        baseURL = configuration?.baseURL ?? ""
        apiKey = ""
        status = nil
        statusIsError = false
    }

    private func connectionDraft() throws -> ChatModelConnection {
        try ChatModelConnection(
            provider: provider, baseURL: baseURL, apiKey: apiKey, reusing: savedConfiguration?.connection
        )
    }

    private func configurationDraft() throws -> ChatModelConfiguration {
        let connection = try connectionDraft()
        guard let selectedModel else { throw ChatModelError.missingModel }
        return try ChatModelConfiguration(connection: connection, model: selectedModel)
    }

    private func fetchModels() {
        do {
            let connection = try connectionDraft()
            let previousSelection = selectedModel
            status = "正在获取模型…"
            statusIsError = false
            requestTask = Task { @MainActor in
                do {
                    let models = try await ChatModelClient().listModels(connection: connection)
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
                    _ = try await ChatModelClient().complete(
                        configuration: configuration,
                        messages: [.init(role: .user, content: "请只回复 OK。")],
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
        status = (error as? ChatModelError)?.errorDescription ?? fallback
        statusIsError = true
    }
}
