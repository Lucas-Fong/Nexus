import NotchUsageCore

@MainActor
enum CodexComposerPresentationTests {
    static func run() {
        TestCase.run("Codex 空白状态不生成提示") {
            let state = CodexComposerPresentation.resolve(replyStatus: "  \n ", toolbarStatus: nil)
            TestCase.expectNil(state.transcriptStatusText)
            TestCase.expectNil(state.toolbarStatusText)
        }
        TestCase.run("Codex 回复结束提示去除首尾空白") {
            let state = CodexComposerPresentation.resolve(replyStatus: " 可以继续追问 ", toolbarStatus: nil)
            TestCase.expectEqual(state.transcriptStatusText, "可以继续追问")
            TestCase.expectNil(state.toolbarStatusText)
        }
        TestCase.run("Codex 发送、工具、停止和失败状态保留完整原因") {
            for message in ["正在发送…", "Codex 正在用工具…", "正在停止…", "发送未确认，请重试"] {
                let state = CodexComposerPresentation.resolve(replyStatus: message, toolbarStatus: nil)
                TestCase.expectEqual(state.transcriptStatusText, message)
                TestCase.expectNil(state.toolbarStatusText)
            }
        }
        TestCase.run("Codex 桌面打开失败与回复状态各自保留") {
            let state = CodexComposerPresentation.resolve(replyStatus: "发送未确认，请重试", toolbarStatus: "无法打开 Codex 桌面端")
            TestCase.expectEqual(state.transcriptStatusText, "发送未确认，请重试")
            TestCase.expectEqual(state.toolbarStatusText, "无法打开 Codex 桌面端")
        }
    }
}
