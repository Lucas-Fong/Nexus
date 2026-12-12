import NotchUsageCore

@MainActor
enum CollectionDropStateTests {
    static func run() {
        TestCase.run("抖音粘贴：底部进度沿用网页收藏的标题和队列计数") {
            let stage = "正在本机对齐时间戳（2/4）"
            let state = CollectionDropState.transcribing(detail: stage)
            let queueProgress = CollectionQueueProgress(current: 1, total: 3)
            let presentation = CollectionDropPresentation(state, queueProgress: queueProgress)
            let webCollection = CollectionDropPresentation(.submitting(domain: stage), queueProgress: queueProgress)
            TestCase.expectEqual(state.showsBottomStatus, true)
            TestCase.expectEqual(state.showsDragOverlay, false)
            TestCase.expectEqual(state.showsProgressIndicator, true)
            TestCase.expectEqual(presentation, webCollection)
            TestCase.expectEqual(presentation.title, "收藏中（1/3）")
            TestCase.expectEqual(presentation.detail, stage)
        }

        TestCase.run("收藏投放：已配置链接进入刘海后等待松开") {
            let machine = CollectionDropMachine(isConfigured: { true })
            TestCase.expectEqual(machine.entered(url: "https://example.com/article"), .ready(domain: "example.com"))
            TestCase.expectEqual(machine.state, .ready(domain: "example.com"))
        }

        TestCase.run("收藏投放：未配置时拒绝且不进入提交状态") {
            let machine = CollectionDropMachine(isConfigured: { false })
            TestCase.expectEqual(machine.entered(url: "https://example.com/article"), .notConfigured)
            TestCase.expectEqual(machine.dropped(url: "https://example.com/article"), false)
            TestCase.expectEqual(machine.state, .notConfigured)
        }

        TestCase.run("关闭网页收藏会拒绝链接投放，待办输入仍可用") {
            @MainActor
            final class CollectionSwitch {
                var isEnabled = true
            }

            let collectionSwitch = CollectionSwitch()
            let machine = CollectionDropMachine(
                isCollectionEnabled: { collectionSwitch.isEnabled },
                isConfigured: { true },
                isTaskInputAvailable: { true }
            )
            let url = "https://example.com/article"
            TestCase.expectEqual(machine.entered(url: url), .ready(domain: "example.com"))

            collectionSwitch.isEnabled = false
            TestCase.expectEqual(machine.dropped(url: url), false)
            TestCase.expectEqual(machine.entered(url: url), .idle)
            TestCase.expectEqual(machine.enteredTask(), .readyTask)
            TestCase.expectEqual(machine.droppedTask(), true)
        }

        TestCase.run("收藏投放：非公开链接进入时显示安全错误") {
            let machine = CollectionDropMachine(isConfigured: { true })
            TestCase.expectEqual(machine.entered(url: "https://localhost/article"), .invalidLink)
            TestCase.expectEqual(machine.dropped(url: "https://localhost/article"), false)
        }

        TestCase.run("收藏投放：退出或取消不会提交") {
            let machine = CollectionDropMachine(isConfigured: { true })
            _ = machine.entered(url: "https://example.com/article")
            machine.exited()
            TestCase.expectEqual(machine.state, .idle)
        }

        TestCase.run("收藏投放：目标区内的离开不清空提示") {
            let machine = CollectionDropMachine(isConfigured: { true })
            _ = machine.entered(url: "https://example.com/article")
            machine.exited(isPointerInsideCollectionTarget: true, isDragStillActive: true)
            TestCase.expectEqual(machine.state, .ready(domain: "example.com"))
        }

        TestCase.run("收藏投放：松开后即使指针仍在目标区也会撤销提示") {
            let machine = CollectionDropMachine(isConfigured: { true })
            _ = machine.entered(url: "https://example.com/article")
            machine.exited(isPointerInsideCollectionTarget: true, isDragStillActive: false)
            TestCase.expectEqual(machine.state, .idle)
        }

        TestCase.run("收藏投放：松开后等待回执并展示安全结果") {
            let machine = CollectionDropMachine(isConfigured: { true })
            TestCase.expectEqual(machine.dropped(url: "https://example.com/article"), true)
            TestCase.expectEqual(machine.state, .submitting(domain: "example.com"))
            machine.finished(.submitted(domain: "example.com"))
            TestCase.expectEqual(machine.state, .submitted(domain: "example.com"))
            machine.finished(.failed)
            TestCase.expectEqual(machine.state, .failed)
        }

        TestCase.run("收藏投放：松开后只在卡片底部显示状态") {
            let machine = CollectionDropMachine(isConfigured: { true })
            TestCase.expectEqual(machine.entered(url: "https://example.com/article").showsDragOverlay, true)
            TestCase.expectEqual(machine.dropped(url: "https://example.com/article"), true)
            TestCase.expectEqual(machine.state.showsDragOverlay, false)
            TestCase.expectEqual(machine.state.showsBottomStatus, true)
        }

        TestCase.run("Notion 收藏：完成与降级状态使用明确文案") {
            let machine = CollectionDropMachine(isConfigured: { true })
            TestCase.expectEqual(machine.dropped(url: "https://example.com/article"), true)
            machine.finished(.savedToNotion)
            TestCase.expectEqual(machine.state, .savedToNotion)
            TestCase.expectEqual(CollectionDropPresentation(machine.state).title, "已验证保存到 Notion")

            machine.finished(.savedLinkOnly)
            TestCase.expectEqual(machine.state, .savedLinkOnly)
            TestCase.expectEqual(CollectionDropPresentation(machine.state).title, "已验证保存链接（正文或图片未完成）")
            TestCase.expectEqual(CollectionDropPresentation(.submitting(domain: "example.com")).title, "正在解析并保存")
            TestCase.expectEqual(
                CollectionDropPresentation(
                    .submitting(domain: "example.com"),
                    queueProgress: .init(current: 1, total: 3)
                ).title,
                "收藏中（1/3）"
            )
            TestCase.expectEqual(
                CollectionDropPresentation(
                    .submitting(domain: "这是一个很长很长的文章标题"),
                    queueProgress: .init(current: 1, total: 3)
                ).detail,
                "这是一个很长很长的文章标题"
            )
        }

        TestCase.run("收藏投放：提交中再次拖入会接收为队列任务") {
            let machine = CollectionDropMachine(isConfigured: { true })
            TestCase.expectEqual(machine.dropped(url: "https://example.com/first"), true)
            TestCase.expectEqual(machine.entered(url: "https://example.com/second"), .ready(domain: "example.com"))
            TestCase.expectEqual(machine.dropped(url: "https://example.com/second"), true)
            TestCase.expectEqual(machine.state, .submitting(domain: "example.com"))
        }
    }
}
