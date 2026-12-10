import Foundation
import NotchUsageCore

struct QuickCaptureService {
    let flomoStore: FileFlomoConfigurationStore
    let notionStore: any NotionMeetingNotesConfigurationStoring
    let feishuStore: FileFeishuConfigurationStore
    let feishuClient: FeishuClient

    func targets() -> [QuickCaptureDestination: String] {
        var targets: [QuickCaptureDestination: String] = [:]
        if (try? flomoStore.load()) != nil {
            targets[.flomo] = "Flomo 笔记"
        }
        if let configuration = try? notionStore.load(), configuration.isReady {
            targets[.notion] = configuration.dataSourceTitle
        }
        if let configuration = try? feishuStore.load(), configuration.noteDocumentsEnabled {
            targets[.feishu] = configuration.personalFolderName(for: .note) ?? "笔记文件夹"
        }
        return targets
    }

    func save(_ note: QuickCaptureNote, to destination: QuickCaptureDestination) async throws -> QuickCaptureResult {
        switch destination {
        case .flomo:
            guard let webhook = try? flomoStore.load() else {
                throw SaveError("请在「工具 → Flomo」配置记录 API。")
            }
            do {
                try await FlomoQuickCaptureClient().save(note, to: webhook)
            } catch FlomoQuickCaptureError.http(let status) where (400..<500).contains(status) {
                throw SaveError("Flomo 拒绝了请求（HTTP \(status)）。请检查记录 API 和会员权限。")
            } catch FlomoQuickCaptureError.serviceRejected(let code) {
                throw SaveError("Flomo 拒绝了请求（\(code)）。请检查记录 API 和会员权限。")
            }
            return .saved(nil)
        case .notion:
            guard let configuration = try? notionStore.load(), configuration.isReady else {
                throw SaveError("请在「工具 → Notion」选择笔记数据库。")
            }
            do {
                let url = try await NotionNotePageCreator().createQuickCapturePage(note, configuration: configuration)
                return .saved(url)
            } catch NotionMeetingNotesPageCreationError.unauthorized {
                throw SaveError("Notion 授权已失效，请在设置中重新连接。")
            } catch NotionMeetingNotesPageCreationError.forbidden {
                throw SaveError("Notion 没有写入笔记数据库的权限，请检查数据库授权。")
            } catch NotionMeetingNotesPageCreationError.rateLimited {
                throw SaveError("Notion 请求频繁，请稍后重试。")
            }
        case .feishu:
            guard let configuration = try? feishuStore.load(), configuration.noteDocumentsEnabled else {
                throw SaveError("请在「工具 → 飞书」选择笔记文件夹。")
            }
            let document = try await feishuClient.createQuickCaptureDocument(note, configuration: configuration)
            if document.contentAdded { return .saved(document.url) }
            return .incomplete(document.url, "飞书文档已创建。正文写入未确认，请打开文档检查。")
        }
    }

    private struct SaveError: LocalizedError {
        let errorDescription: String?

        init(_ message: String) { errorDescription = message }
    }
}
