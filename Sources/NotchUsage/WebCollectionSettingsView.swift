import SwiftUI
import NotchUsageCore

struct WebCollectionSettingsView: View {
    @Binding var isEnabled: Bool
    let destinationStore: any CollectionDestinationStoring
    let openObsidian: () -> Void
    @State private var obsidian: ObsidianCollectionConfiguration?
    let douyinSettings: DouyinCollectionSettingsView
    @State private var destination: CollectionDestination
    @State private var destinationSaveFailed = false

    init(
        isEnabled: Binding<Bool>,
        destinationStore: any CollectionDestinationStoring,
        obsidianStore: FileObsidianCollectionStore,
        openObsidian: @escaping () -> Void,
        douyinSettings: DouyinCollectionSettingsView
    ) {
        _isEnabled = isEnabled
        self.destinationStore = destinationStore
        self.douyinSettings = douyinSettings
        self.openObsidian = openObsidian
        _obsidian = State(initialValue: try? obsidianStore.load())
        _destination = State(initialValue: (try? destinationStore.load()) ?? .disabled)
    }

    var body: some View {
        GroupBox("收藏入口") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("启用网页收藏", isOn: $isEnabled)
                    .toggleStyle(.switch)
                Picker("收藏到", selection: Binding(
                    get: { destination },
                    set: { selectDestination($0) }
                )) {
                    if destination == .disabled {
                        Text("请选择").tag(CollectionDestination.disabled)
                    }
                    Text("Notion").tag(CollectionDestination.notion)
                    Text("Obsidian").tag(CollectionDestination.obsidian)
                    Text("飞书").tag(CollectionDestination.feishu)
                    Text("Cubox").tag(CollectionDestination.cubox)
                }
                .pickerStyle(.menu)

                if destination == .obsidian {
                    HStack {
                        if let obsidian {
                            Text("保存至 \(obsidian.displayName)").lineLimit(2)
                        } else {
                            Text("请先连接 Obsidian 仓库。").foregroundStyle(.orange)
                        }
                        Spacer()
                        Button("设置 Obsidian", action: openObsidian)
                    }
                }

                Text("拖入公开网页链接，或复制后点击工作台的「粘贴」。关闭网页收藏时，抖音转录入口也暂停，已保存的配置会保留。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if destinationSaveFailed {
                    Text("保存收藏去向失败，请重试。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Divider()

                douyinSettings
                    .padding(.leading, 16)
                    .disabled(!isEnabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private func selectDestination(_ selection: CollectionDestination) {
        do {
            try destinationStore.select(selection)
            destination = selection
            destinationSaveFailed = false
        } catch {
            destinationSaveFailed = true
        }
    }
}
