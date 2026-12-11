import Foundation
import NotchUsageCore

struct QuickCaptureService {
    let flomoStore: FileFlomoConfigurationStore
    let notionQuickCaptureStore: any NotionMeetingNotesConfigurationStoring
    let feishuStore: FileFeishuConfigurationStore
    let feishuClient: FeishuClient

    func targets() -> [QuickCaptureDestination: String] {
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
        return targets
    }

    func save(_ note: QuickCaptureNote, to destination: QuickCaptureDestination) async throws -> QuickCaptureResult {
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
        }
    }

    private struct SaveError: LocalizedError {
        let errorDescription: String?

        init(_ message: String) { errorDescription = message }
    }
}
