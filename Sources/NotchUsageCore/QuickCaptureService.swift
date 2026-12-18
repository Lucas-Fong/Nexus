import Foundation

public enum QuickCaptureDestination: String, CaseIterable, Identifiable, Sendable {
    case flomo = "Flomo"
    case notion = "Notion"
    case feishu = "飞书"
    case obsidian = "Obsidian"

    public static let preferenceKey = "quickCaptureDestination"

    public var id: Self { self }

    public var settings: PopupWorkspaceSettingsSection {
        switch self {
        case .flomo: .flomo
        case .notion: .notion
        case .feishu: .feishu
        case .obsidian: .obsidian
        }
    }
}

public enum QuickCaptureResult: Sendable {
    case saved(URL?)
    case incomplete(URL, String)
}

public struct QuickCaptureService: Sendable {
    public static let obsidianSetupMessage = "请在「工具 → Obsidian」连接仓库后再保存速记。"

    private let flomoStore: FileFlomoConfigurationStore
    private let notionQuickCaptureStore: any NotionMeetingNotesConfigurationStoring
    private let feishuStore: FileFeishuConfigurationStore
    private let feishuClient: FeishuClient
    private let obsidianStore: FileObsidianCollectionStore

    public init(
        flomoStore: FileFlomoConfigurationStore, notionQuickCaptureStore: any NotionMeetingNotesConfigurationStoring,
        feishuStore: FileFeishuConfigurationStore, feishuClient: FeishuClient,
        obsidianStore: FileObsidianCollectionStore = .init()
    ) {
        self.flomoStore = flomoStore
        self.notionQuickCaptureStore = notionQuickCaptureStore
        self.feishuStore = feishuStore
        self.feishuClient = feishuClient
        self.obsidianStore = obsidianStore
    }

    public func targets() -> [QuickCaptureDestination: String] {
        var targets: [QuickCaptureDestination: String] = [:]
        if (try? flomoStore.load()) != nil {
            targets[.flomo] = "Flomo 笔记"
        }
        if let configuration = try? notionQuickCaptureStore.load(), configuration.isReady {
            targets[.notion] = configuration.dataSourceTitle
        }
        if let configuration = try? feishuStore.load(), configuration.quickCaptureDocumentsEnabled {
            targets[.feishu] = configuration.personalFolderName(for: .quickCapture) ?? "速记文件夹"
        }
        if let configuration = try? obsidianStore.load() {
            targets[.obsidian] = configuration.displayName(for: configuration.quickCaptureFolder)
        }
        return targets
    }

    public func save(_ note: QuickCaptureNote, to destination: QuickCaptureDestination) async throws -> QuickCaptureResult {
        switch destination {
        case .flomo:
            guard let webhook = try? flomoStore.load() else {
                throw SaveError("请在「工具 → Flomo」配置记录 API。")
            }
            try await FlomoQuickCaptureClient().save(note, to: webhook)
            return .saved(nil)
        case .notion:
            guard let configuration = try? notionQuickCaptureStore.load(), configuration.isReady else {
                throw SaveError("请在「工具 → Notion」选择速记数据库。")
            }
            do {
                let url = try await NotionNotePageCreator().createQuickCapturePage(note, configuration: configuration)
                return .saved(url)
            } catch NotionMeetingNotesPageCreationError.unauthorized {
                throw SaveError("Notion 授权已失效，请在设置中重新连接。")
            } catch NotionMeetingNotesPageCreationError.forbidden {
                throw SaveError("Notion 没有写入速记数据库的权限，请检查数据库授权。")
            } catch NotionMeetingNotesPageCreationError.rateLimited {
                throw SaveError("Notion 请求频繁，请稍后重试。")
            }
        case .feishu:
            guard let configuration = try? feishuStore.load(), configuration.quickCaptureDocumentsEnabled else {
                throw SaveError("请在「工具 → 飞书」选择速记文件夹。")
            }
            let document = try await feishuClient.createQuickCaptureDocument(note, configuration: configuration)
            if document.contentAdded { return .saved(document.url) }
            let contents = note.images.isEmpty ? "正文" : "正文或图片"
            return .incomplete(document.url, "飞书文档已创建。\(contents)写入未确认，请打开文档检查。")
        case .obsidian:
            guard let configuration = try? obsidianStore.load() else {
                throw SaveError(Self.obsidianSetupMessage)
            }
            do {
                let document = try await ObsidianNoteWriter(store: obsidianStore)
                    .createQuickCapture(note, configuration: configuration)
                return .saved(document.openURL ?? document.fileURL)
            } catch let error as ObsidianCollectionError {
                throw error
            } catch {
                throw SaveError("未能保存速记，请检查 Obsidian 仓库配置后重试。")
            }
        }
    }

    private struct SaveError: LocalizedError {
        let errorDescription: String?

        init(_ message: String) { errorDescription = message }
    }
}
