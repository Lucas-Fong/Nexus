import SwiftUI
import NotchUsageCore

struct WorkspaceDefaultModelPicker: View {
    let platform: String
    @Binding var selection: String?
    let autoLoad: Bool
    var showsSettingsRow = false
    let loadOptions: () async throws -> [WorkspaceModelOption]
    @State private var options: [WorkspaceModelOption]?
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var showsDetails = false

    private var current: WorkspaceModelSelection {
        WorkspaceModelSelection(id: selection, options: options)
    }

    var body: some View {
        Group {
            if showsSettingsRow {
                settingsRow
            } else {
                inlinePicker
            }
        }
        // 保持原有的页面加载时机，打开和关闭详情不重复查询模型。
        .task(id: autoLoad) {
            if autoLoad { await refresh() }
        }
    }

    private var settingsRow: some View {
        let model = current
        return SettingsDetailRow(
            symbol: "cpu", title: "默认模型", detail: model.label ?? "跟随 \(platform)",
            status: model.status(isLoading: isLoading, failed: loadError != nil),
            active: loadError == nil && !model.isUnavailable && options?.isEmpty != true
        ) { showsDetails = true }
        .truncationMode(.middle)
        .sheet(isPresented: $showsDetails) {
            SettingsDetailSheet(title: "默认模型") {
                Text("用于在 Nexus 新建的 \(platform) 对话。")
                    .font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    modelPicker
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(current.label ?? "跟随 \(platform)")
                    Spacer(minLength: 0)
                    refreshButton.fixedSize()
                }
                if let status {
                    Text(status)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .onExitCommand { showsDetails = false }
        }
    }

    private var inlinePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("默认模型")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 12)
                modelPicker
                refreshButton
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
    }

    private var modelPicker: some View {
        Picker("默认模型", selection: $selection) {
            Text("跟随 \(platform)").tag(nil as String?)
            if let selection, current.option == nil {
                Text(current.isUnavailable ? "\(selection)（当前不可用）" : selection)
                    .tag(Optional(selection))
            }
            ForEach(options ?? []) { option in
                Text(option.menuLabel(in: options))
                    .tag(Optional(option.id))
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .accessibilityLabel("默认模型")
        .frame(maxWidth: 254)
    }

    private var refreshButton: some View {
        Button("刷新模型") { Task { await refresh() } }
            .disabled(isLoading)
    }

    private var status: String? {
        if isLoading { return "正在读取 \(platform) 模型…" }
        if let loadError { return loadError }
        if options?.isEmpty == true { return "\(platform) 暂未返回可选模型。" }
        return current.option?.description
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
