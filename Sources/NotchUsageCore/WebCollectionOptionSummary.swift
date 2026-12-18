/// Summarizes saved options without exposing credentials or treating a saved switch as a connection check.
public struct WebCollectionOptionSummary: Equatable, Sendable {
    public let detail: String
    public let status: String
    public let active: Bool

    public init(douyin mode: DouyinSpeechMode, routing: WorkspacePasteRouting, collectionEnabled: Bool) {
        active = collectionEnabled && routing.disabledRoute(for: .douyin) == nil
        if !routing.douyin {
            status = "未启用"
            detail = mode.title
        } else if !collectionEnabled {
            status = "已暂停"
            detail = "网页收藏已关闭"
        } else if !routing.collection {
            status = "已暂停"
            detail = "请在「粘贴」中启用网页收藏"
        } else {
            status = "已启用"
            detail = mode.title
        }
    }

    public init(picGo configuration: PicGoCollectionConfiguration?) {
        guard let configuration else {
            active = false
            status = "读取失败"
            detail = "无法读取 PicGo 配置"
            return
        }
        active = configuration.isEnabled
        status = active ? "已启用" : "未启用"
        if configuration.github.isValid {
            detail = active ? "收藏到 Notion 时转存图片" : "已保存 GitHub 图床配置"
        } else if configuration.github.hasInput {
            detail = "请补全 GitHub 图床配置"
        } else {
            detail = "尚未配置 GitHub 图床"
        }
    }
}
