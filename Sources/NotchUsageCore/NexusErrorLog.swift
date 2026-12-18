import Combine
import Foundation

/// A stable, human-readable handle for one collection submission in the current process.
/// The source address has already had credentials, query parameters, and fragments removed.
public struct NexusCollectionLogTask: Equatable, Hashable, Sendable {
    public let identifier: String
    public let sourceAddress: String

    fileprivate init(identifier: String, sourceAddress: String) {
        self.identifier = identifier
        self.sourceAddress = sourceAddress
    }
}

public enum NexusTaskLogOutcome: String, Equatable, Sendable {
    case submitted = "已提交收藏服务"
    case savedToNotion = "已写入 Notion"
    case savedToObsidian = "已写入 Obsidian"
    case savedToFeishu = "已写入飞书"
    case savedLinkOnly = "已保存原始链接"
    case notConfigured = "未配置收藏目标"
    case invalidLink = "无效收藏地址"
    case inProgress = "提交未开始"
    case unconfirmed = "提交未确认"
    case failed = "失败"

    public init(_ result: CollectionSubmissionResult) {
        switch result {
        case .submitted:
            self = .submitted
        case .savedToNotion:
            self = .savedToNotion
        case .savedToObsidian:
            self = .savedToObsidian
        case let .savedToFeishu(linkOnly):
            self = linkOnly ? .savedLinkOnly : .savedToFeishu
        case .savedLinkOnly:
            self = .savedLinkOnly
        case .notConfigured:
            self = .notConfigured
        case .invalidLink:
            self = .invalidLink
        case .inProgress:
            self = .inProgress
        case .unconfirmed:
            self = .unconfirmed
        case .failed, .failedWithMessage:
            self = .failed
        }
    }
}

public enum NexusLogLevel: Sendable {
    case information
    case error

    fileprivate var label: String {
        switch self {
        case .information: "过程"
        case .error: "错误"
        }
    }
}

/// Bounded, non-sensitive facts exchanged at collection component boundaries.
/// These values deliberately contain counts and classified outcomes only; they never retain article
/// text, credentials, request payloads, response bodies, or Notion page identifiers.
public enum NexusCollectionLogDetail: Equatable, Sendable {
    case webCaptureOutput(
        nodeCount: Int,
        imageCount: Int,
        videoCount: Int,
        notionBlockCount: Int,
        notionBatchCount: Int
    )
    case picGoImageInput(imageCount: Int)
    case picGoImageOutput(imageCount: Int)
    case notionSchemaCheckFailure(NotionPageWriterError)
    case notionWriteInput(blockCount: Int, batchCount: Int)
    case notionWriteFailure(NotionPageWriterError)
    case feishuWriteFailure(FeishuError)

    fileprivate var inputText: String? {
        switch self {
        case let .picGoImageInput(imageCount):
            "PicGo 原图：\(imageCount) 张"
        case let .notionWriteInput(blockCount, batchCount):
            "Notion 正文：\(blockCount) 个块（\(batchCount) 批）"
        case .webCaptureOutput, .picGoImageOutput, .notionSchemaCheckFailure, .notionWriteFailure, .feishuWriteFailure:
            nil
        }
    }

    fileprivate var outputText: String? {
        switch self {
        case let .webCaptureOutput(nodeCount, imageCount, videoCount, notionBlockCount, notionBatchCount):
            "网页正文：\(nodeCount) 个节点、\(imageCount) 张图片、\(videoCount) 个视频；Notion 块：\(notionBlockCount) 个（\(notionBatchCount) 批）"
        case let .picGoImageOutput(imageCount):
            "PicGo 已转存 \(imageCount) 张原图"
        case .picGoImageInput, .notionSchemaCheckFailure, .notionWriteInput, .notionWriteFailure, .feishuWriteFailure:
            nil
        }
    }

    fileprivate var previewFailureReason: String? {
        // Permission errors can carry dynamic operation, resource and scope strings.
        switch self {
        case .feishuWriteFailure(.missingScopes):
            "飞书应用缺少 API 权限（99991672）"
        case let .feishuWriteFailure(.resourceForbidden(_, _, _, code)):
            "飞书资源访问被拒绝（\(code)）"
        default:
            failureReason
        }
    }

    fileprivate var failureReason: String? {
        let error: NotionPageWriterError
        switch self {
        case let .notionSchemaCheckFailure(failure), let .notionWriteFailure(failure):
            error = failure
        case let .feishuWriteFailure(failure):
            return failure.errorDescription?.replacingOccurrences(of: "\n", with: " ")
        default:
            return nil
        }
        return switch error {
        case .invalidConfiguration:
            "Notion 收藏配置无效"
        case .unauthorized:
            "Notion 授权失效（401）"
        case .forbidden:
            "Notion 没有写入该数据源的权限（403）"
        case .rateLimited:
            "Notion 请求被限流（429）"
        case .requestFailed:
            "Notion 请求未成功"
        case .transportFailed:
            "Notion 网络请求失败"
        case .requestTimedOut:
            "Notion 请求超时（-1001）"
        case .secureConnectionFailed:
            "Notion TLS 握手失败（-1200）"
        case .invalidSchema:
            "Notion 数据源字段不符合收藏配置"
        case .malformedResponse:
            "Notion 返回的数据无法校验"
        case .verificationFailed:
            "Notion 写后回读与原内容不一致"
        case .videoCreateUnconfirmed:
            "Notion 未确认新笔记是否创建"
        }
    }
}

/// Fixed process and failure stages that are safe to expose in a support export.
/// Raw errors, source HTML, request payloads, credentials, and service responses intentionally
/// cannot cross this API.
public enum NexusErrorLogEvent: Equatable, Sendable {
    case collectionTaskStarted(queuePosition: Int?, queueTotal: Int?)
    case webCaptureStarted
    case webCaptureSucceeded
    case webCaptureFailed
    case webCaptureStaticDocumentUnavailable
    case webCaptureStaticDocumentRejected
    case picGoCollectionConfigurationFailed
    case picGoRuntimeConfigurationStarted
    case picGoRuntimeConfigurationFailed
    case picGoImageUploadStarted
    case picGoImageUploadSucceeded
    case picGoImageUploadFailed
    case notionSchemaCheckStarted
    case notionSchemaCheckFailed
    case notionCollectionWriteStarted
    case notionCollectionWriteSucceeded
    case notionCollectionWriteFailed
    case notionFallbackWriteStarted
    case notionFallbackWriteSucceeded
    case notionFallbackWriteFailed
    case obsidianCollectionWriteStarted
    case obsidianCollectionWriteSucceeded
    case obsidianCollectionWriteFailed
    case feishuCollectionWriteStarted
    case feishuCollectionWriteSucceeded
    case feishuCollectionWriteFailed
    case cuboxSubmissionStarted
    case cuboxSubmissionFailed
    case collectionTaskFinished(NexusTaskLogOutcome)
    case codexDispatchFailed
    case errorLogExportFailed

    public var component: String {
        switch self {
        case .collectionTaskStarted, .collectionTaskFinished:
            "收藏任务"
        case .webCaptureStarted, .webCaptureSucceeded, .webCaptureFailed,
             .webCaptureStaticDocumentUnavailable, .webCaptureStaticDocumentRejected:
            "网页收藏"
        case .picGoCollectionConfigurationFailed, .picGoRuntimeConfigurationStarted, .picGoRuntimeConfigurationFailed,
             .picGoImageUploadStarted, .picGoImageUploadSucceeded, .picGoImageUploadFailed:
            "PicGo"
        case .notionSchemaCheckStarted, .notionSchemaCheckFailed,
             .notionCollectionWriteStarted, .notionCollectionWriteSucceeded, .notionCollectionWriteFailed,
             .notionFallbackWriteStarted, .notionFallbackWriteSucceeded, .notionFallbackWriteFailed:
            "Notion"
        case .obsidianCollectionWriteStarted, .obsidianCollectionWriteSucceeded, .obsidianCollectionWriteFailed:
            "Obsidian"
        case .feishuCollectionWriteStarted, .feishuCollectionWriteSucceeded, .feishuCollectionWriteFailed:
            "飞书"
        case .cuboxSubmissionStarted, .cuboxSubmissionFailed:
            "Cubox"
        case .codexDispatchFailed:
            "Codex"
        case .errorLogExportFailed:
            "支持"
        }
    }

    public var level: NexusLogLevel {
        switch self {
        case .webCaptureFailed, .webCaptureStaticDocumentUnavailable, .webCaptureStaticDocumentRejected,
             .picGoCollectionConfigurationFailed, .picGoRuntimeConfigurationFailed, .picGoImageUploadFailed,
             .notionSchemaCheckFailed,
             .notionCollectionWriteFailed, .feishuCollectionWriteFailed, .obsidianCollectionWriteFailed,
             .notionFallbackWriteFailed, .cuboxSubmissionFailed, .codexDispatchFailed,
             .errorLogExportFailed:
            .error
        case let .collectionTaskFinished(outcome):
            outcome == .failed ? .error : .information
        case .collectionTaskStarted, .webCaptureStarted, .webCaptureSucceeded,
             .picGoRuntimeConfigurationStarted, .picGoImageUploadStarted, .picGoImageUploadSucceeded,
             .notionSchemaCheckStarted, .notionCollectionWriteStarted, .notionCollectionWriteSucceeded,
             .notionFallbackWriteStarted, .notionFallbackWriteSucceeded, .cuboxSubmissionStarted,
             .obsidianCollectionWriteStarted, .obsidianCollectionWriteSucceeded,
             .feishuCollectionWriteStarted, .feishuCollectionWriteSucceeded:
            .information
        }
    }

    public var message: String {
        switch self {
        case .collectionTaskStarted:
            "开始处理收藏任务"
        case .webCaptureStarted:
            "开始解析收藏网页"
        case .webCaptureSucceeded:
            "已解析网页标题和正文"
        case .webCaptureFailed:
            "网页正文捕捉失败"
        case .webCaptureStaticDocumentUnavailable:
            "公众号公开正文未返回"
        case .webCaptureStaticDocumentRejected:
            "公众号静态正文未通过结构校验"
        case .picGoCollectionConfigurationFailed:
            "PicGo 图床配置读取失败"
        case .picGoRuntimeConfigurationStarted:
            "开始生成 PicGo 临时配置"
        case .picGoRuntimeConfigurationFailed:
            "PicGo 临时配置生成失败"
        case .picGoImageUploadStarted:
            "开始转存正文原图"
        case .picGoImageUploadSucceeded:
            "正文原图已转存"
        case .picGoImageUploadFailed:
            "PicGo 原图转存失败"
        case .notionSchemaCheckStarted:
            "开始检查 Notion 收藏库字段"
        case .notionSchemaCheckFailed:
            "Notion 收藏库字段检查失败"
        case .notionCollectionWriteStarted:
            "开始写入 Notion 收藏正文"
        case .notionCollectionWriteSucceeded:
            "Notion 收藏正文已写入并通过回读"
        case .notionCollectionWriteFailed:
            "Notion 收藏正文写入失败"
        case .notionFallbackWriteStarted:
            "开始回退写入原始链接"
        case .notionFallbackWriteSucceeded:
            "已回退保存原始链接"
        case .notionFallbackWriteFailed:
            "Notion 回退链接写入失败"
        case .obsidianCollectionWriteStarted:
            "开始写入 Obsidian 笔记"
        case .obsidianCollectionWriteSucceeded:
            "Obsidian 笔记已写入"
        case .obsidianCollectionWriteFailed:
            "Obsidian 笔记写入失败"
        case .feishuCollectionWriteStarted:
            "开始写入飞书收藏文档"
        case .feishuCollectionWriteSucceeded:
            "飞书收藏文档已写入"
        case .feishuCollectionWriteFailed:
            "飞书收藏文档写入失败"
        case .cuboxSubmissionStarted:
            "开始提交收藏请求"
        case .cuboxSubmissionFailed:
            "Cubox 收藏请求未确认"
        case let .collectionTaskFinished(outcome):
            "任务结束：\(outcome.rawValue)"
        case .codexDispatchFailed:
            "Codex 任务派发失败"
        case .errorLogExportFailed:
            "错误日志文件导出失败"
        }
    }

    fileprivate var queueProgress: CollectionQueueProgress? {
        guard case let .collectionTaskStarted(queuePosition, queueTotal) = self,
              let queuePosition,
              let queueTotal else {
            return nil
        }
        return .init(current: queuePosition, total: queueTotal)
    }

    fileprivate var taskOutcome: NexusTaskLogOutcome? {
        guard case let .collectionTaskFinished(outcome) = self else { return nil }
        return outcome
    }
}

/// A redacted terminal reason supplied by the capture session. It deliberately identifies only
/// the capture boundary, never an address, response body, cookie, or credential.
public enum WebCaptureFailureStage: Equatable, Sendable {
    case generic
    case staticDocumentUnavailable
    case staticDocumentRejected

    public var errorLogEvent: NexusErrorLogEvent {
        switch self {
        case .generic:
            .webCaptureFailed
        case .staticDocumentUnavailable:
            .webCaptureStaticDocumentUnavailable
        case .staticDocumentRejected:
            .webCaptureStaticDocumentRejected
        }
    }
}

/// Keeps a short-lived, bounded account of classified collection task events for the current
/// Nexus process. The log is memory-only so a support export cannot become a credential store.
public final class NexusErrorLog: @unchecked Sendable {
    public struct RecentError: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let occurredAt: Date
        public let message: String
        public let taskIdentifier: String?
        public let failureReason: String?
    }

    private struct Entry: Sendable {
        let occurredAt: Date
        let event: NexusErrorLogEvent
        let task: NexusCollectionLogTask?
        let title: String?
        let detail: NexusCollectionLogDetail?
    }

    private let maximumEntries: Int
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var entries: [Entry] = []
    // Keep only safe summaries, even when later progress events fill the export buffer.
    private var errorSummaries: [RecentError] = []
    private let errorChanges = PassthroughSubject<Void, Never>()
    private var nextCollectionTaskOrdinal = 1

    public var recentErrors: [RecentError] {
        lock.withLock { errorSummaries }
    }

    public var errorRecorded: AnyPublisher<Void, Never> {
        errorChanges.eraseToAnyPublisher()
    }

    public init(
        maximumEntries: Int = 100,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.maximumEntries = max(1, maximumEntries)
        self.now = now
    }

    public func beginCollectionTask(
        sourceURL: URL,
        queuePosition: Int? = nil,
        queueTotal: Int? = nil
    ) -> NexusCollectionLogTask {
        lock.lock()
        let task = NexusCollectionLogTask(
            identifier: String(format: "收藏-%03d", nextCollectionTaskOrdinal),
            sourceAddress: Self.redactedSourceAddress(sourceURL)
        )
        nextCollectionTaskOrdinal += 1
        append(
            .init(
                occurredAt: now(),
                event: .collectionTaskStarted(queuePosition: queuePosition, queueTotal: queueTotal),
                task: task,
                title: nil,
                detail: nil
            )
        )
        lock.unlock()
        return task
    }

    public func record(
        _ event: NexusErrorLogEvent,
        task: NexusCollectionLogTask? = nil,
        title: String? = nil,
        detail: NexusCollectionLogDetail? = nil
    ) {
        lock.lock()
        let occurredAt = now()
        append(
            .init(
                occurredAt: occurredAt,
                event: event,
                task: task,
                title: title.map(Self.redactedTitle),
                detail: detail
            )
        )
        if event.level == .error {
            errorSummaries.insert(RecentError(
                occurredAt: occurredAt,
                message: event.message,
                taskIdentifier: task?.identifier,
                failureReason: detail?.previewFailureReason
            ), at: 0)
            if errorSummaries.count > 5 { errorSummaries.removeLast() }
        }
        lock.unlock()
        if event.level == .error { errorChanges.send() }
    }

    public func finish(_ task: NexusCollectionLogTask, outcome: NexusTaskLogOutcome) {
        record(.collectionTaskFinished(outcome), task: task)
    }

    public func exportText(now exportDate: Date = .now) -> String {
        lock.lock()
        let snapshot = entries
        lock.unlock()

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines = [
            "Nexus 收藏任务诊断日志",
            "导出时间：\(formatter.string(from: exportDate))",
            "范围：当前运行期间最近 \(maximumEntries) 条诊断事件",
            "说明：地址已移除用户名、密码、查询参数和锚点；不包含 Token、Cookie、网页正文、页面 ID 或原始错误文本。",
            ""
        ]

        guard !snapshot.isEmpty else {
            lines.append("当前运行期间没有可导出的诊断记录。")
            return lines.joined(separator: "\n") + "\n"
        }

        let taskGroups = orderedTaskGroups(from: snapshot)
        var previousTaskFinishedAt: Date?
        for group in taskGroups {
            appendTaskGroup(
                group,
                to: &lines,
                formatter: formatter,
                previousTaskFinishedAt: &previousTaskFinishedAt
            )
        }

        let applicationEntries = snapshot.filter { $0.task == nil }
        if !applicationEntries.isEmpty {
            if !taskGroups.isEmpty { lines.append("") }
            lines.append("应用级事件（未关联收藏任务）")
            lines.append(String(repeating: "-", count: 76))
            lines.append(contentsOf: applicationEntries.map { entry in
                "\(formatter.string(from: entry.occurredAt))  [\(entry.event.level.label)] [\(entry.event.component)] \(entry.event.message)"
            })
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private func append(_ entry: Entry) {
        entries.append(entry)
        if entries.count > maximumEntries {
            entries.removeFirst(entries.count - maximumEntries)
        }
    }

    private func orderedTaskGroups(from entries: [Entry]) -> [[Entry]] {
        var order: [NexusCollectionLogTask] = []
        var groups: [NexusCollectionLogTask: [Entry]] = [:]
        for entry in entries {
            guard let task = entry.task else { continue }
            if groups[task] == nil { order.append(task) }
            groups[task, default: []].append(entry)
        }
        return order.compactMap { groups[$0] }
    }

    private func appendTaskGroup(
        _ entries: [Entry],
        to lines: inout [String],
        formatter: ISO8601DateFormatter,
        previousTaskFinishedAt: inout Date?
    ) {
        guard let first = entries.first,
              let task = first.task else { return }
        let startedAt = entries.first(where: { if case .collectionTaskStarted = $0.event { return true }; return false })?.occurredAt ?? first.occurredAt
        let finishedEntry = entries.last(where: { $0.event.taskOutcome != nil })
        let latestTitle = entries.compactMap(\.title).last
        let queueProgress = entries.compactMap { $0.event.queueProgress }.first

        if !lines.isEmpty, lines.last != "" { lines.append("") }
        lines.append(String(repeating: "=", count: 76))
        lines.append("任务编号：\(task.identifier)")
        lines.append("启动时间：\(formatter.string(from: startedAt))")
        if let previousTaskFinishedAt {
            lines.append("与上一任务完成的间隔：\(Self.durationText(from: previousTaskFinishedAt, to: startedAt))")
        }
        if let queueProgress {
            lines.append("队列位置：\(queueProgress.current)/\(queueProgress.total)")
        }
        lines.append("功能：网页收藏")
        lines.append("输入：")
        lines.append("  来源地址：\(task.sourceAddress)")
        for input in Self.unique(entries.compactMap { $0.detail?.inputText }) {
            lines.append("  \(input)")
        }
        lines.append("输出：")
        lines.append("  标题：\(latestTitle ?? "未获取")")
        for output in Self.unique(entries.compactMap { $0.detail?.outputText }) {
            lines.append("  \(output)")
        }
        if let outcome = finishedEntry?.event.taskOutcome {
            lines.append("  结果：\(outcome.rawValue)")
        }
        let failureReasons = Self.unique(entries.compactMap { $0.detail?.failureReason })
        if failureReasons.count == 1, let failureReason = failureReasons.first {
            lines.append("失败原因：\(failureReason)")
        } else if !failureReasons.isEmpty {
            lines.append("失败原因：")
            lines.append(contentsOf: failureReasons.map { "  \($0)" })
        }
        lines.append("过程事件：")
        lines.append(contentsOf: entries.map { entry in
            "  [+\(Self.durationText(from: startedAt, to: entry.occurredAt))] [\(entry.event.component)] \(entry.event.message)"
        })
        if let finishedEntry, let outcome = finishedEntry.event.taskOutcome {
            lines.append("结束时间：\(formatter.string(from: finishedEntry.occurredAt))")
            lines.append("结束结果：\(outcome.rawValue)")
            lines.append("总耗时：\(Self.durationText(from: startedAt, to: finishedEntry.occurredAt))")
            previousTaskFinishedAt = finishedEntry.occurredAt
        } else {
            lines.append("结束结果：仍在进行或终态记录已超过保留上限")
        }
    }

    private static func redactedSourceAddress(_ sourceURL: URL) -> String {
        guard var components = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false) else {
            return "无可用来源地址"
        }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        return components.url?.absoluteString ?? "无可用来源地址"
    }

    private static func unique(_ values: [String]) -> [String] {
        var known = Set<String>()
        return values.filter { known.insert($0).inserted }
    }

    private static func redactedTitle(_ title: String) -> String {
        let whitespaceNormalized = title
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        let printable = String(whitespaceNormalized.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F
        })
        let normalized = printable
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard normalized.count > 160 else { return normalized }
        return String(normalized.prefix(159)) + "…"
    }

    private static func durationText(from start: Date, to end: Date) -> String {
        String(format: "%.1f 秒", max(0, end.timeIntervalSince(start)))
    }
}
