import NotchUsageCore

@MainActor
enum NaviDesktopTranscriptTests {
    static func run() {
        TestCase.run("Navi distinguishes the composer placeholder from a user draft") {
            TestCase.expectEqual(NaviDesktopTranscript.isComposerHint("说事、贴原话、拖文件都行；输入 / 可调用 Skill；输入@可引用材料"), true)
            TestCase.expectEqual(NaviDesktopTranscript.isComposerHint("继续补充内容，或输入 / 调用 Skill…"), true)
            TestCase.expectEqual(NaviDesktopTranscript.isComposerHint("继续补充刚刚的消息"), false)
        }
        TestCase.run("Navi reports the actual installation and permission requirements before sending") {
            TestCase.expectEqual(NaviDesktopAvailability(installed: false, trusted: false, running: false), .notInstalled)
            TestCase.expectEqual(NaviDesktopAvailability(installed: true, trusted: false, running: true), .authorizationRequired)
            TestCase.expectEqual(NaviDesktopAvailability(installed: true, trusted: true, running: false), .notRunning)
            TestCase.expectEqual(NaviDesktopAvailability(installed: true, trusted: true, running: true), .ready)
        }

        TestCase.run("Navi reads the latest reply while the stop control is visible") {
            let snapshot = NaviDesktopTranscript.parse([
                text("已完成的提问"), text("刚刚"), button("复制用户消息"),
                group([text("Navi 第一轮答复"), button("复制 Markdown"), text("1 分钟前")]),
                text("请继续"), text("刚刚"), button("复制用户消息"),
                button("Navi 正在处理"), group([text("Navi 这是已生成的文字")]),
                button("添加资料"), .init(role: "AXTextArea", text: "继续补充内容…"),
                button("停止本轮整理（ESC）")
            ])
            TestCase.expectEqual(snapshot.turns.map(\.prompt), ["已完成的提问", "请继续"])
            TestCase.expectEqual(snapshot.turns.map(\.reply), ["第一轮答复", "这是已生成的文字"])
            TestCase.expectEqual(snapshot.isGenerating, true)
            TestCase.expectEqual(snapshot.matches(turnCount: 2, latestPrompt: "请继续"), true)
            TestCase.expectEqual(snapshot.matches(turnCount: 2, latestPrompt: "另一段对话"), false)
        }

        TestCase.run("Navi separates the attached file metadata from the prompt and reads a nested reply") {
            let snapshot = NaviDesktopTranscript.parse([
                group([text("10:25"), group([text("用户")]), group([text("请读测试附件")]),
                       text("测试 附件.txt"), text("24 B"), text("刚刚"), button("复制用户消息")]),
                group([button("Navi 回顾了 2 条历史"),
                       group([group([]), group([text("Navi")]), group([text("验收码已读出")]),
                              button("分享链接"), button("复制 Markdown"), text("刚刚")])]),
                button("发送")
            ])
            TestCase.expectEqual(snapshot.matches(turnCount: 1, latestPrompt: "请读测试附件"), true)
            TestCase.expectEqual(snapshot.turns.last?.reply, "验收码已读出")
        }

        TestCase.run("Navi joins inline text within each paragraph and keeps the real paragraph break") {
            let snapshot = NaviDesktopTranscript.parse([
                text("请说明"), text("刚刚"), button("复制用户消息"),
                group([group([text("Navi")]),
                       group([text("目前你"), text("没有权限查看本周的报告"), text("。请联系负责人。")]),
                       group([text("查阅 "), .init(role: "AXLink", children: [text("Weekly Report")]), text(" 获取说明。")]),
                       button("复制 Markdown")]),
                button("发送")
            ])
            TestCase.expectEqual(snapshot.turns.last?.reply,
                                 "目前你没有权限查看本周的报告。请联系负责人。\n查阅 Weekly Report 获取说明。")
        }

        TestCase.run("Navi keeps explicit line breaks and distinct list items") {
            let snapshot = NaviDesktopTranscript.parse([
                text("请列出来"), text("刚刚"), button("复制用户消息"),
                group([group([text("Navi")]),
                       group([text("第一行"), .init(role: "AXLineBreak"), text("第二行")]),
                       .init(role: "AXList", children: [
                           group([.init(role: "AXListMarker", text: "1."), text("事项一")]),
                           group([.init(role: "AXListMarker", text: "2. "), text("事项二")])
                       ]),
                       button("复制 Markdown")]),
                button("发送")
            ])
            TestCase.expectEqual(snapshot.turns.last?.reply, "第一行\n第二行\n1. 事项一\n2. 事项二")
        }

        TestCase.run("Stopping Navi preserves the turn for a follow-up") {
            let stopped = NaviDesktopTranscript.parse([
                group([text("请继续")]), text("刚刚"), button("复制用户消息"),
                group([text("Navi 已停止本轮处理。")]), button("发送")
            ])
            TestCase.expectEqual(stopped.turns.last?.prompt, "请继续")
            TestCase.expectEqual(stopped.turns.last?.wasStopped, true)
            TestCase.expectEqual(stopped.isGenerating, false)
        }

        TestCase.run("Navi recognizes a desktop follow-up as part of the same conversation") {
            let original = [
                text("原问题"), text("刚刚"), button("复制用户消息"), group([text("Navi 原回复")])
            ]
            let anchor = NaviDesktopTranscript.parse(original + [button("发送")]).anchor
            let continued = NaviDesktopTranscript.parse(original + [
                text("测试"), text("刚刚"), button("复制用户消息"),
                group([text("Navi 测试正常")]), button("发送")
            ])

            TestCase.expectEqual(anchor?.matches(continued, allowingFollowUps: true), true)
            TestCase.expectEqual(anchor?.matches(continued), false)
            TestCase.expectEqual(continued.turns.last?.reply, "测试正常")
        }

        TestCase.run("Navi rejects a different conversation that starts with the same prompt") {
            let original = NaviDesktopTranscript.parse([
                text("测试"), text("刚刚"), button("复制用户消息"), group([text("Navi 原回复")]), button("发送")
            ])
            let different = NaviDesktopTranscript.parse([
                text("测试"), text("刚刚"), button("复制用户消息"), group([text("Navi 其他回复")]),
                text("追问"), text("刚刚"), button("复制用户消息"), group([text("Navi 其他答案")]), button("发送")
            ])
            TestCase.expectEqual(original.anchor?.matches(different, allowingFollowUps: true), false)
        }

        TestCase.run("Navi keeps following an unchanged research status until the late reply") {
            let prompt = [text("请分析"), text("刚刚"), button("复制用户消息")]
            let researching = NaviDesktopTranscript.parse(prompt + [
                button("Navi 正在查看相关材料"), button("停止本轮整理（ESC）")
            ])
            let finished = NaviDesktopTranscript.parse(prompt + [
                group([text("Navi 这是分析结果"), button("复制 Markdown")]), button("发送")
            ])
            var wait = NaviDesktopReplyWait()

            TestCase.expectEqual(wait.observe(researching, elapsed: .zero), .waiting)
            TestCase.expectEqual(wait.observe(researching, elapsed: .seconds(181)), .waitingLonger)
            TestCase.expectEqual(wait.observe(nil, elapsed: .seconds(182)), .waitingLonger)
            TestCase.expectEqual(wait.observe(finished, elapsed: .seconds(205)), .finished)
            TestCase.expectEqual(finished.turns.last?.reply, "这是分析结果")
        }

        TestCase.run("Navi times out when the compose controls stay unreadable after active work") {
            let researching = NaviDesktopTranscript.parse([
                text("请分析"), text("刚刚"), button("复制用户消息"),
                button("Navi 正在查看相关材料"), button("停止本轮整理（ESC）")
            ])
            var wait = NaviDesktopReplyWait()

            TestCase.expectEqual(wait.observe(researching, elapsed: .zero), .waiting)
            TestCase.expectEqual(wait.observe(researching, elapsed: .seconds(120)), .waiting)
            TestCase.expectEqual(wait.observe(nil, elapsed: .seconds(181)), .waitingLonger)
            TestCase.expectEqual(wait.observe(nil, elapsed: .seconds(301)), .timedOut)
        }
    }

    private static func text(_ value: String) -> NaviDesktopNode { .init(role: "AXStaticText", text: value) }
    private static func button(_ value: String) -> NaviDesktopNode { .init(role: "AXButton", text: value) }
    private static func group(_ nodes: [NaviDesktopNode]) -> NaviDesktopNode { .init(role: "AXGroup", children: nodes) }
}
