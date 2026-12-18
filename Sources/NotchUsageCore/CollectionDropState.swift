import Foundation

public enum CollectionDropState: Equatable, Sendable {
    case idle
    case ready(domain: String)
    case notConfigured
    case invalidLink
    case submitting(domain: String)
    case transcribing(detail: String)
    case transcriptionReady
    case transcriptionFailed
    case submitted(domain: String)
    case savedToNotion
    case savedToObsidian(externalImageCount: Int)
    case savedToFeishu(linkOnly: Bool)
    case savedLinkOnly
    case unconfirmed
    case failed
    case failedWithMessage(String)
    case clipboardEmpty
    case clipboardInvalidLink
    case clipboardNotConfigured
    case clipboardRouteDisabled(WorkspacePasteRoute)
    case readyTask
    case taskInputUnavailable
    case recognizingTask
    case taskAdded(title: String)
    case noActionableTask
    case imageTextNotFound
    case unreadableImage
    case taskFailed
}

public extension CollectionDropState {
    var showsProgressIndicator: Bool {
        switch self {
        case .submitting, .transcribing: true
        default: false
        }
    }

    /// 拖拽尚未松开时才遮住卡片；提交后应立即还原原始工作台。
    var showsDragOverlay: Bool {
        switch self {
        case .ready, .readyTask, .notConfigured, .invalidLink, .taskInputUnavailable:
            true
        case .idle, .submitting, .transcribing, .transcriptionReady, .transcriptionFailed,
             .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu, .savedLinkOnly, .unconfirmed, .failed, .failedWithMessage,
             .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured, .clipboardRouteDisabled, .recognizingTask,
             .taskAdded, .noActionableTask, .imageTextNotFound, .unreadableImage, .taskFailed:
            false
        }
    }

    /// 投放后的进度与结果显示在工作台底部，不再继续占用拖拽遮罩。
    var showsBottomStatus: Bool {
        switch self {
        case .submitting, .transcribing, .transcriptionReady, .transcriptionFailed,
             .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu, .savedLinkOnly, .unconfirmed, .failed, .failedWithMessage,
             .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured, .clipboardRouteDisabled, .taskInputUnavailable,
             .recognizingTask, .taskAdded, .noActionableTask, .imageTextNotFound, .unreadableImage, .taskFailed:
            true
        case .idle, .ready, .readyTask, .notConfigured, .invalidLink:
            false
        }
    }
}

public struct CollectionDropPresentation: Equatable, Sendable {
    public let title: String
    public let detail: String

    public init(_ state: CollectionDropState, queueProgress: CollectionQueueProgress? = nil) {
        switch state {
        case .idle:
            title = ""
            detail = ""
        case let .ready(domain):
            title = "松开即可收藏"
            detail = domain
        case .notConfigured:
            title = "请在设置中开启并配置网页收藏"
            detail = ""
        case .invalidLink:
            title = "仅支持公开 HTTPS 链接"
            detail = ""
        case .clipboardEmpty:
            title = "剪贴板为空"
            detail = "请复制文本、图片或网页链接"
        case .clipboardInvalidLink:
            title = "剪贴板内容无法识别"
            detail = ""
        case .clipboardNotConfigured:
            title = "请在设置中开启并配置网页收藏"
            detail = ""
        case let .clipboardRouteDisabled(route):
            title = "\(route.title)的粘贴分流已关闭"
            detail = route == .douyin ? "可在「网页收藏 → 抖音转录」开启" : "可在「功能入口 → 粘贴」开启"
        case .readyTask:
            title = "松开识别为待办"
            detail = "文字会发送给已配置的模型，图片原图留在本机"
        case .taskInputUnavailable:
            title = "请先配置对话模型并连接滴答清单"
            detail = ""
        case .recognizingTask:
            title = "正在识别并添加待办"
            detail = ""
        case let .taskAdded(taskTitle):
            title = "已添加待办"
            detail = taskTitle
        case .noActionableTask:
            title = "未识别到待办"
            detail = ""
        case .imageTextNotFound:
            title = "图片中没有识别到文字"
            detail = ""
        case .unreadableImage:
            title = "图片无法读取"
            detail = ""
        case .taskFailed:
            title = "待办识别失败，请稍后重试"
            detail = ""
        case let .submitting(detail), let .transcribing(detail):
            if let queueProgress {
                title = "收藏中（\(queueProgress.current)/\(queueProgress.total)）"
            } else {
                title = "正在解析并保存"
            }
            self.detail = detail
        case .transcriptionReady:
            title = "转录完成"
            detail = ""
        case .transcriptionFailed:
            title = "转录未完成"
            detail = "请查看转录窗口"
        case .submitted:
            title = "已提交，正在归档"
            detail = ""
        case .savedToNotion:
            title = "已验证保存到 Notion"
            detail = ""
        case let .savedToObsidian(count):
            title = "已保存到 Obsidian"
            detail = count > 0 ? "\(count) 张图片保留原图链接" : ""
        case let .savedToFeishu(linkOnly):
            title = linkOnly ? "已保存原链接到飞书" : "已保存到飞书文档"
            detail = ""
        case .savedLinkOnly:
            title = "已验证保存链接（正文或图片未完成）"
            detail = ""
        case .unconfirmed:
            title = "保存状态未确认"
            detail = "请稍后检查收藏列表"
        case .failed:
            title = "保存失败，请稍后重试"
            detail = ""
        case let .failedWithMessage(message):
            title = "保存失败"
            detail = message
        }
    }
}

@MainActor
public final class CollectionDropMachine {
    public private(set) var state: CollectionDropState = .idle

    private let isCollectionEnabled: @MainActor () -> Bool
    private let isConfigured: @MainActor () -> Bool
    private let isTaskInputAvailable: @MainActor () -> Bool

    public init(
        isCollectionEnabled: @escaping @MainActor () -> Bool = { true },
        isConfigured: @escaping @MainActor () -> Bool = { true },
        isTaskInputAvailable: @escaping @MainActor () -> Bool = { false }
    ) {
        self.isCollectionEnabled = isCollectionEnabled
        self.isConfigured = isConfigured
        self.isTaskInputAvailable = isTaskInputAvailable
    }

    @discardableResult
    public func entered(url: String) -> CollectionDropState {
        state = stateForCandidate(url)
        return state
    }

    public func exited() {
        switch state {
        case .ready, .readyTask, .notConfigured, .invalidLink, .taskInputUnavailable:
            state = .idle
        case .idle, .submitting, .transcribing, .transcriptionReady, .transcriptionFailed,
             .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu, .savedLinkOnly, .unconfirmed, .failed, .failedWithMessage,
             .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured, .clipboardRouteDisabled, .recognizingTask,
             .taskAdded, .noActionableTask, .imageTextNotFound, .unreadableImage, .taskFailed:
            break
        }
    }

    public func exited(isPointerInsideCollectionTarget: Bool, isDragStillActive: Bool) {
        guard isPointerInsideCollectionTarget, isDragStillActive else {
            exited()
            return
        }
    }

    @discardableResult
    public func dropped(url: String) -> Bool {
        let candidate = stateForCandidate(url)
        guard case let .ready(domain) = candidate else {
            state = candidate
            return false
        }
        state = .submitting(domain: domain)
        return true
    }

    public func finished(_ result: CollectionSubmissionResult) {
        switch result {
        case let .submitted(domain): state = .submitted(domain: domain)
        case .savedToNotion: state = .savedToNotion
        case let .savedToObsidian(count): state = .savedToObsidian(externalImageCount: count)
        case let .savedToFeishu(linkOnly): state = .savedToFeishu(linkOnly: linkOnly)
        case .savedLinkOnly: state = .savedLinkOnly
        case .notConfigured: state = .notConfigured
        case .invalidLink: state = .invalidLink
        case .inProgress:
            if case .submitting = state { return }
            state = .unconfirmed
        case .unconfirmed: state = .unconfirmed
        case .failed: state = .failed
        case let .failedWithMessage(message): state = .failedWithMessage(message)
        }
    }

    @discardableResult
    public func enteredTask() -> CollectionDropState {
        state = isTaskInputAvailable() ? .readyTask : .taskInputUnavailable
        return state
    }

    @discardableResult
    public func droppedTask() -> Bool {
        guard isTaskInputAvailable() else {
            state = .taskInputUnavailable
            return false
        }
        state = .recognizingTask
        return true
    }

    public func updateTaskStatus(_ status: CollectionDropState) {
        guard status.isTaskStatus else { return }
        state = status
    }

    public func reset() {
        state = .idle
    }

    private func stateForCandidate(_ url: String) -> CollectionDropState {
        guard isCollectionEnabled() else { return .idle }
        guard let source = CollectionURLValidator.source(from: url) else { return .invalidLink }
        guard isConfigured() else { return .notConfigured }
        return .ready(domain: source.domain)
    }
}

private extension CollectionDropState {
    var isTaskStatus: Bool {
        switch self {
        case .readyTask, .taskInputUnavailable, .recognizingTask, .taskAdded, .noActionableTask,
             .imageTextNotFound, .unreadableImage, .taskFailed:
            true
        case .idle, .ready, .notConfigured, .invalidLink, .submitting, .transcribing, .transcriptionReady, .transcriptionFailed,
             .submitted, .savedToNotion, .savedToObsidian, .savedToFeishu,
             .savedLinkOnly, .unconfirmed, .failed, .failedWithMessage, .clipboardEmpty, .clipboardInvalidLink, .clipboardNotConfigured, .clipboardRouteDisabled:
            false
        }
    }
}
