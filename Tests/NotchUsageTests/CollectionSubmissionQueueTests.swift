import NotchUsageCore

@MainActor
enum CollectionSubmissionQueueTests {
    static func run() {
        TestCase.run("收藏队列：保留各条链接提交时选定的飞书目录") {
            var queue = CollectionSubmissionQueue<CollectionSubmission>()
            let initial = FeishuConfiguration(
                appID: "cli_test", appSecret: "test-only", tableURL: "", folderURL: "",
                collectionFolderURL: "https://team.feishu.cn/drive/folder/first"
            )
            let updated = FeishuConfiguration(
                appID: "cli_test", appSecret: "test-only", tableURL: "", folderURL: "",
                collectionFolderURL: "https://team.feishu.cn/drive/folder/second"
            )
            queue.enqueue(.init(sourceText: "https://example.com/one", target: .feishu(initial)))
            _ = queue.startNext()
            queue.enqueue(.init(sourceText: "https://example.com/two", target: .feishu(initial)))
            queue.enqueue(.init(sourceText: "https://example.com/three", target: .feishu(updated)))
            queue.finishCurrent()
            TestCase.expectEqual(queue.startNext()?.target, .feishu(initial))
            queue.finishCurrent()
            TestCase.expectEqual(queue.startNext()?.target, .feishu(updated))
        }

        TestCase.run("收藏队列：统一累计已处理的项与总项数") {
            var queue = CollectionSubmissionQueue<String>()
            queue.enqueue("https://example.com/first")
            TestCase.expectEqual(queue.startNext(), "https://example.com/first")
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 1))

            queue.enqueue("https://example.com/second")
            queue.enqueue("https://example.com/third")
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 3))

            TestCase.expectEqual(queue.finishCurrent(), false)
            TestCase.expectEqual(queue.startNext(), "https://example.com/second")
            TestCase.expectEqual(queue.progress, .init(current: 2, total: 3))

            TestCase.expectEqual(queue.finishCurrent(), false)
            TestCase.expectEqual(queue.startNext(), "https://example.com/third")
            TestCase.expectEqual(queue.progress, .init(current: 3, total: 3))
        }

        TestCase.run("收藏队列：同一时刻只派发一个链接") {
            var queue = CollectionSubmissionQueue<String>()
            queue.enqueue("https://example.com/first")
            queue.enqueue("https://example.com/second")

            TestCase.expectEqual(queue.startNext(), "https://example.com/first")
            TestCase.expectNil(queue.startNext())
            TestCase.expectEqual(queue.finishCurrent(), false)
            TestCase.expectEqual(queue.startNext(), "https://example.com/second")
            TestCase.expectEqual(queue.finishCurrent(), true)
        }

        TestCase.run("收藏队列：跳过正在处理和等待中的重复网页链接") {
            var queue = CollectionSubmissionQueue<CollectionSubmission>(deduplicationKey: { $0.queueURLKey })
            let first = CollectionSubmission(sourceText: "https://example.com/first", target: .unconfigured)
            let second = CollectionSubmission(sourceText: "https://example.com/second", target: .unconfigured)

            TestCase.expectEqual(queue.enqueue(first), true)
            TestCase.expectEqual(queue.enqueue(first), false)
            TestCase.expectEqual(queue.startNext()?.sourceText, first.sourceText)
            TestCase.expectEqual(queue.enqueue(first), false)
            TestCase.expectEqual(queue.enqueue(second), true)
            TestCase.expectEqual(queue.enqueue(second), false)
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 2))

            TestCase.expectEqual(queue.finishCurrent(), false)
            TestCase.expectEqual(queue.startNext()?.sourceText, second.sourceText)
            TestCase.expectEqual(queue.finishCurrent(), true)
            TestCase.expectNil(queue.startNext())

            TestCase.expectEqual(queue.enqueue(first), true)
            TestCase.expectEqual(queue.startNext()?.sourceText, first.sourceText)
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 1))
        }

        TestCase.run("收藏队列：比较规范化链接并保留查询参数与锚点差异") {
            var queue = CollectionSubmissionQueue<CollectionSubmission>(deduplicationKey: { $0.queueURLKey })
            let original = CollectionSubmission(sourceText: "https://example.com", target: .unconfigured)
            let equivalent = CollectionSubmission(sourceText: "HTTPS://EXAMPLE.COM:443/", target: .unconfigured)
            let query = CollectionSubmission(sourceText: "https://example.com/?page=2", target: .unconfigured)
            let fragment = CollectionSubmission(sourceText: "https://example.com/#section", target: .unconfigured)

            TestCase.expectEqual(queue.enqueue(original), true)
            TestCase.expectEqual(queue.enqueue(equivalent), false)
            TestCase.expectEqual(queue.enqueue(query), true)
            TestCase.expectEqual(queue.enqueue(fragment), true)
            TestCase.expectEqual(queue.startNext()?.sourceText, original.sourceText)
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 3))
        }

        TestCase.run("收藏队列：网址与视频共享计数，同类保持顺序，异类可以并行") {
            var queue = CollectionSubmissionQueue<String>(kind: { $0.hasPrefix("video") ? .transcription : .web })
            queue.enqueue("video-1")
            TestCase.expectEqual(queue.startNext(), "video-1")
            queue.enqueue("video-2")
            queue.enqueue("web-1")
            queue.enqueue("web-2")
            TestCase.expectEqual(queue.startNext(), "web-1")
            TestCase.expectNil(queue.startNext())
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 4))

            TestCase.expectEqual(queue.finishCurrent(in: .web), false)
            TestCase.expectEqual(queue.startNext(), "web-2")
            TestCase.expectEqual(queue.progress, .init(current: 2, total: 4))
            TestCase.expectEqual(queue.isProcessing(.transcription), true)

            TestCase.expectEqual(queue.finishCurrent(in: .transcription), false)
            TestCase.expectEqual(queue.startNext(), "video-2")
            TestCase.expectEqual(queue.progress, .init(current: 3, total: 4))
            TestCase.expectEqual(queue.finishCurrent(in: .transcription), true)
            TestCase.expectEqual(queue.progress, .init(current: 4, total: 4))
            TestCase.expectEqual(queue.finishCurrent(in: .web), true)
            TestCase.expectNil(queue.progress)

            queue.enqueue("web-3")
            TestCase.expectEqual(queue.startNext(), "web-3")
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 1))
        }
    }
}
