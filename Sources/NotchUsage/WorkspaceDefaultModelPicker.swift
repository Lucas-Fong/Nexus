import SwiftUI
import NotchUsageCore

struct WorkspaceDefaultModelPicker: View {
    let platform: String
    @Binding var selection: String?
    let autoLoad: Bool
    let loadOptions: () async throws -> [WorkspaceModelOption]
    @State private var options: [WorkspaceModelOption]?
    @State private var isLoading = false
    @State private var loadError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("默认模型")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 12)
                Picker("默认模型", selection: $selection) {
                    Text("跟随 \(platform)").tag(nil as String?)
                    if let selection, options?.contains(where: { $0.id == selection }) != true {
                        Text(options == nil ? selection : "\(selection)（当前不可用）")
                            .tag(Optional(selection))
                    }
                    ForEach(options ?? []) { option in
                        Text(optionLabel(option))
                            .tag(Optional(option.id))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("默认模型")
                .frame(maxWidth: 254)
                Button("刷新模型") { Task { await refresh() } }
                    .disabled(isLoading)
            }
            Text("用于在 Nexus 新建的 \(platform) 对话。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let status {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: autoLoad) {
            if autoLoad { await refresh() }
        }
    }

    private var status: String? {
        if isLoading { return "正在读取 \(platform) 模型…" }
        if let loadError { return loadError }
        if options?.isEmpty == true { return "\(platform) 暂未返回可选模型。" }
        return options?.first(where: { $0.id == selection })?.description
    }

    private func optionLabel(_ option: WorkspaceModelOption) -> String {
        if option.displayName.isEmpty { return option.id }
        let hasDuplicate = options?.contains { $0.id != option.id && $0.displayName == option.displayName } == true
        return hasDuplicate ? "\(option.displayName) · \(option.id)" : option.displayName
    }

    private func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let loaded = try await loadOptions()
            guard !Task.isCancelled else { return }
            options = loaded
        } catch UsageClientError.cliNotFound {
            loadError = "找不到本机 \(platform) CLI，暂时无法读取模型列表。"
        } catch {
            loadError = "读取模型列表失败，可以点击「刷新模型」重试。"
        }
    }
}
