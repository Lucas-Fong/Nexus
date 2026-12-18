import Foundation
import NotchUsageCore

@MainActor
enum NexusErrorLogTests {
    static func run() {
        TestCase.run("错误预览：只保留最近五条错误，按记录顺序倒排，过程事件不挤占名额") {
            let log = NexusErrorLog(now: { Date(timeIntervalSince1970: 0) })
            log.record(.webCaptureStarted)
            TestCase.expectEqual(log.recentErrors, [])

            log.record(.webCaptureFailed)
            log.record(.picGoImageUploadFailed)
            log.record(.notionCollectionWriteFailed)
            log.record(.webCaptureSucceeded)
            log.record(.codexDispatchFailed)
            log.record(.codexDispatchFailed)
            log.record(.errorLogExportFailed)
            for _ in 0..<100 { log.record(.webCaptureSucceeded) }

            let recent = log.recentErrors
            TestCase.expectEqual(recent.map(\.message), [
                "错误日志文件导出失败", "Codex 任务派发失败", "Codex 任务派发失败",
                "Notion 收藏正文写入失败", "PicGo 原图转存失败"
            ])
            TestCase.expectEqual(Set(recent.map(\.id)).count, 5)
            TestCase.expectEqual(log.exportText().contains("Codex 任务派发失败"), false)
        }

        TestCase.run("错误预览：使用任务编号和分类原因，排除标题、链接和动态权限文本") {
            let date = Date(timeIntervalSince1970: 1234)
            let log = NexusErrorLog(now: { date })
            let task = log.beginCollectionTask(sourceURL: URL(string: "https://example.com/private?token=secret")!)
            log.record(.notionSchemaCheckFailed, task: task, title: "private title",
                       detail: .notionSchemaCheckFailure(.unauthorized))
            log.record(.feishuCollectionWriteFailed, task: task, detail: .feishuWriteFailure(
                .missingScopes(operation: "private operation", scopes: ["private scope"], suggested: "private suggestion")
            ))
            log.finish(task, outcome: .savedLinkOnly)

            let recent = log.recentErrors
            TestCase.expectEqual(recent.count, 2)
            TestCase.expectEqual(recent.last?.occurredAt, date)
            TestCase.expectEqual(recent.last?.taskIdentifier, task.identifier)
            TestCase.expectEqual(recent.last?.failureReason, "Notion 授权失效（401）")
            TestCase.expectEqual(recent.first?.failureReason, "飞书应用缺少 API 权限（99991672）")
            TestCase.expectEqual(String(describing: recent).contains("private"), false)
        }

        TestCase.run("错误日志：空运行导出可读说明") {
            let log = NexusErrorLog()
            let text = log.exportText(now: Date(timeIntervalSince1970: 0))

            TestCase.expectEqual(text.contains("当前运行期间没有可导出的诊断记录。"), true)
            TestCase.expectEqual(text.contains("Nexus 收藏任务诊断日志"), true)
        }

        TestCase.run("错误日志：仅保留最近一百条固定事件") {
            let log = NexusErrorLog()
            for _ in 0..<120 {
                log.record(.webCaptureFailed)
            }

            let text = log.exportText(now: Date(timeIntervalSince1970: 0))
            let occurrences = text.components(separatedBy: "网页正文捕捉失败").count - 1
            TestCase.expectEqual(occurrences, 100)
        }

        TestCase.run("错误日志：导出不包含来源地址或凭据字段") {
            let log = NexusErrorLog()
            log.record(.notionFallbackWriteFailed)

            let text = log.exportText(now: Date(timeIntervalSince1970: 0))
            TestCase.expectEqual(text.contains("[Notion] Notion 回退链接写入失败"), true)
            TestCase.expectEqual(text.contains("https://"), false)
            TestCase.expectEqual(text.localizedCaseInsensitiveContains("bearer "), false)
            TestCase.expectEqual(text.localizedCaseInsensitiveContains("access_token="), false)
            TestCase.expectEqual(text.localizedCaseInsensitiveContains("session="), false)
        }

        TestCase.run("错误日志：公众号静态正文失败只记录安全阶段") {
            let log = NexusErrorLog()
            log.record(.webCaptureStaticDocumentUnavailable)
            log.record(.webCaptureStaticDocumentRejected)

            let text = log.exportText(now: Date(timeIntervalSince1970: 0))

            TestCase.expectEqual(text.contains("公众号公开正文未返回"), true)
            TestCase.expectEqual(text.contains("公众号静态正文未通过结构校验"), true)
            TestCase.expectEqual(text.contains("https://"), false)
            TestCase.expectEqual(text.localizedCaseInsensitiveContains("cookie="), false)
        }

        TestCase.run("错误日志：Notion 字段检查失败单独显示 TLS 握手错误") {
            let log = NexusErrorLog()
            let task = log.beginCollectionTask(sourceURL: URL(string: "https://example.com/article")!)
            log.record(.notionSchemaCheckStarted, task: task)
            log.record(.notionSchemaCheckFailed, task: task, detail: .notionSchemaCheckFailure(.secureConnectionFailed))
            log.finish(task, outcome: .failed)

            let text = log.exportText()
            TestCase.expectEqual(text.contains("[Notion] 开始检查 Notion 收藏库字段"), true)
            TestCase.expectEqual(text.contains("[Notion] Notion 收藏库字段检查失败"), true)
            TestCase.expectEqual(text.contains("失败原因：Notion TLS 握手失败（-1200）"), true)
            TestCase.expectEqual(text.contains("Notion 收藏正文写入失败"), false)
        }

        TestCase.run("网页捕捉失败阶段映射到对应的安全错误日志") {
            TestCase.expectEqual(
                WebCaptureFailureStage.staticDocumentUnavailable.errorLogEvent,
                .webCaptureStaticDocumentUnavailable
            )
            TestCase.expectEqual(
                WebCaptureFailureStage.staticDocumentRejected.errorLogEvent,
                .webCaptureStaticDocumentRejected
            )
            TestCase.expectEqual(
                WebCaptureFailureStage.generic.errorLogEvent,
                .webCaptureFailed
            )
        }

        TestCase.run("错误日志：按收藏任务输出安全参数、过程、结果和任务间隔") {
            let clock = ErrorLogTestClock(dates: [
                0, 1, 2, 3, 4,
                10, 12
            ].map(Date.init(timeIntervalSince1970:)))
            let log = NexusErrorLog(now: { clock.next() })
            let first = log.beginCollectionTask(
                sourceURL: URL(string: "https://reader.example.com/articles/42?access_token=secret#comments")!,
                queuePosition: 1,
                queueTotal: 2
            )
            log.record(.webCaptureStarted, task: first)
            log.record(.webCaptureSucceeded, task: first, title: "  可\n定位的文章标题  ")
            log.record(.picGoImageUploadFailed, task: first)
            log.finish(first, outcome: .failed)

            let second = log.beginCollectionTask(
                sourceURL: URL(string: "https://reader.example.com/articles/43?signature=another-secret")!,
                queuePosition: 1,
                queueTotal: 1
            )
            log.finish(second, outcome: .savedLinkOnly)

            let text = log.exportText(now: Date(timeIntervalSince1970: 20))

            TestCase.expectEqual(text.contains("任务编号：收藏-001"), true)
            TestCase.expectEqual(text.contains("启动时间：1970-01-01T00:00:00.000Z"), true)
            TestCase.expectEqual(text.contains("队列位置：1/2"), true)
            TestCase.expectEqual(text.contains("来源地址：https://reader.example.com/articles/42"), true)
            TestCase.expectEqual(text.contains("标题：可 定位的文章标题"), true)
            TestCase.expectEqual(text.contains("[+1.0 秒] [网页收藏] 开始解析收藏网页"), true)
            TestCase.expectEqual(text.contains("[+3.0 秒] [PicGo] PicGo 原图转存失败"), true)
            TestCase.expectEqual(text.contains("结束结果：失败"), true)
            TestCase.expectEqual(text.contains("总耗时：4.0 秒"), true)
            TestCase.expectEqual(text.contains("任务编号：收藏-002"), true)
            TestCase.expectEqual(text.contains("与上一任务完成的间隔：6.0 秒"), true)
            TestCase.expectEqual(text.contains("结束结果：已保存原始链接"), true)
            TestCase.expectEqual(text.contains("access_token=secret"), false)
            TestCase.expectEqual(text.contains("signature=another-secret"), false)
            TestCase.expectEqual(text.contains("#comments"), false)
        }

        TestCase.run("错误日志：收藏任务包含功能、输入、输出与安全失败原因") {
            let clock = ErrorLogTestClock(dates: [0, 1, 2, 3, 4].map(Date.init(timeIntervalSince1970:)))
            let log = NexusErrorLog(now: { clock.next() })
            let task = log.beginCollectionTask(
                sourceURL: URL(string: "https://x.com/example/article/42?tracking=secret")!,
                queuePosition: 1,
                queueTotal: 1
            )
            log.record(
                .webCaptureSucceeded,
                task: task,
                title: "示例文章",
                detail: .webCaptureOutput(
                    nodeCount: 357,
                    imageCount: 14,
                    videoCount: 5,
                    notionBlockCount: 362,
                    notionBatchCount: 5
                )
            )
            log.record(
                .notionCollectionWriteStarted,
                task: task,
                detail: .notionWriteInput(blockCount: 362, batchCount: 5)
            )
            log.record(
                .notionCollectionWriteFailed,
                task: task,
                detail: .notionWriteFailure(.verificationFailed)
            )
            log.finish(task, outcome: .failed)

            let text = log.exportText(now: Date(timeIntervalSince1970: 10))

            TestCase.expectEqual(text.contains("功能：网页收藏"), true)
            TestCase.expectEqual(text.contains("输入："), true)
            TestCase.expectEqual(text.contains("来源地址：https://x.com/example/article/42"), true)
            TestCase.expectEqual(text.contains("输出："), true)
            TestCase.expectEqual(text.contains("网页正文：357 个节点、14 张图片、5 个视频；Notion 块：362 个（5 批）"), true)
            TestCase.expectEqual(text.contains("结果：失败"), true)
            TestCase.expectEqual(text.contains("失败原因：Notion 写后回读与原内容不一致"), true)
            TestCase.expectEqual(text.contains("tracking=secret"), false)
        }
    }
}

private final class ErrorLogTestClock: @unchecked Sendable {
    private var dates: [Date]

    init(dates: [Date]) {
        self.dates = dates
    }

    func next() -> Date {
        dates.removeFirst()
    }
}
