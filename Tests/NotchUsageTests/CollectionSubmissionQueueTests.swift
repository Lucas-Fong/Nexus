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

        TestCase.run("收藏队列：进度显示当前项与剩余项") {
            var queue = CollectionSubmissionQueue<String>()
            queue.enqueue("https://example.com/first")
            TestCase.expectEqual(queue.startNext(), "https://example.com/first")
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 1))

            queue.enqueue("https://example.com/second")
            queue.enqueue("https://example.com/third")
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 3))

            TestCase.expectEqual(queue.finishCurrent(), false)
            TestCase.expectEqual(queue.startNext(), "https://example.com/second")
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 2))

            TestCase.expectEqual(queue.finishCurrent(), false)
            TestCase.expectEqual(queue.startNext(), "https://example.com/third")
            TestCase.expectEqual(queue.progress, .init(current: 1, total: 1))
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
    }
}
