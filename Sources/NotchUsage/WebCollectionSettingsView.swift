import SwiftUI
import NotchUsageCore

struct WebCollectionSettingsView: View {
    @Binding var isEnabled: Bool
    @Binding var routing: WorkspacePasteRouting
    @Binding var defaultMode: DouyinSpeechMode
    let destinationStore: any CollectionDestinationStoring
    let picGoStore: FilePicGoCollectionConfigurationStore
    let loadLocation: (CollectionDestination) -> String?
    let openService: (PopupWorkspaceSettingsSection) -> Void

    @State private var destination: CollectionDestination = .disabled
    @State private var location: String?
    @State private var destinationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsPrimaryControl(title: "启用网页收藏", detail: entryDetail) {
                Toggle("启用网页收藏", isOn: $isEnabled)
                    .labelsHidden().toggleStyle(.switch)
            }

            SettingsListGroup(title: "收藏去向") {
                destinationRow
            }

            SettingsListGroup(title: "转录与图片") {
                DouyinCollectionSettingsView(
                    routing: $routing, defaultMode: $defaultMode, collectionEnabled: isEnabled
                )
                SettingsRowDivider()
                PicGoCollectionSettingsView(store: picGoStore)
            }
        }
        .onAppear {
            do {
                showDestination(try destinationStore.load())
            } catch {
                destinationError = "无法读取收藏去向，请重新选择。"
            }
        }
    }

    private var entryDetail: String {
        if !isEnabled { return "网页收藏和抖音转录已暂停，保留去向和相关配置。" }
        if !routing.collection { return "可拖入公开网页链接。要使用粘贴，请在「粘贴」中启用网页收藏。" }
        return "拖入公开网页链接，或复制链接后点击工作台的「粘贴」。"
    }

    private var destinationRow: some View {
        HStack(spacing: 12) {
            SettingsRowIcon(symbol: "bookmark", active: location != nil)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("收藏到").fontWeight(.medium)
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
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                    Spacer(minLength: 0)
                    if let service = destination.settingsSection {
                        Button("设置 \(service.rawValue)") { openService(service) }.fixedSize()
                    }
                }
                Group {
                    if let location {
                        Text(location).foregroundStyle(.secondary).textSelection(.enabled)
                    } else if destinationError == nil {
                        Text(destination.missingLocationHint).foregroundStyle(.secondary)
                    }
                    if let destinationError {
                        Text(destinationError).foregroundStyle(.orange)
                    }
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func showDestination(_ selection: CollectionDestination) {
        destination = selection
        location = loadLocation(selection)
        destinationError = nil
    }

    private func selectDestination(_ selection: CollectionDestination) {
        do {
            try destinationStore.select(selection)
            showDestination(selection)
        } catch {
            destinationError = "保存收藏去向失败，请重试。"
        }
    }
}

private extension CollectionDestination {
    var settingsSection: PopupWorkspaceSettingsSection? {
        switch self {
        case .disabled: nil
        case .notion: .notion
        case .obsidian: .obsidian
        case .feishu: .feishu
        case .cubox: .cubox
        }
    }

    var missingLocationHint: String {
        switch self {
        case .disabled: "请选择保存网页的服务。"
        case .notion: "请先设置 Notion 收藏数据库。"
        case .obsidian: "请先连接 Obsidian 仓库。"
        case .feishu: "请先设置飞书收藏文件夹。"
        case .cubox: "请先配置 Cubox 收藏 API。"
        }
    }
}
