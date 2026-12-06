import NotchUsageCore

@MainActor
enum CollectionSubmissionQueueTests {
    static func run() {
        TestCase.run("收藏队列：进度显示当前项与剩余项") {
            var queue = CollectionSubmissionQueue()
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
            var queue = CollectionSubmissionQueue()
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
