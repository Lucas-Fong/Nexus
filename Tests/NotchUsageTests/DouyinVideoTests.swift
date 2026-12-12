import Foundation
import NotchUsageCore

@MainActor
enum DouyinVideoTests {
    static func run() {
        TestCase.run("抖音转录：从中文分享文字提取第一个视频链接，去掉跟踪参数") {
            let link = DouyinVideoLink.parse("复制这段话： https://www.douyin.com/video/7716073331531177960?share_token=x，打开抖音 https://v.douyin.com/abc/")
            TestCase.expectEqual(link?.absoluteString, "https://www.douyin.com/video/7716073331531177960")
            TestCase.expectNil(DouyinVideoLink.parse("https://douyin.com.example.org/video/7716073331531177960"))
            TestCase.expectNil(DouyinVideoLink.parse("https://www.douyin.com/user/123"))
            TestCase.expectEqual(
                DouyinVideoLink.parse("链接 https://v.douyin.com/abc/ 复制打开")?.absoluteString,
                "https://v.douyin.com/abc/"
            )
        }

        TestCase.run("抖音转录：识别聊天转发中带转义的整段分享文字") {
            let share = #"3.89 复制打开抖音，看看【健身笔记的作品】训练记录 # 训练... https\://v.douyin.com/sample_12/ 02/17 :1pm c@N.Ji RXZ:/ 。"#
            TestCase.expectEqual(DouyinVideoLink.parse(share)?.absoluteString, "https://v.douyin.com/sample_12/")
        }

        TestCase.run("抖音转录：保留所有识别文本，在停顿和长段处断开") {
            let paragraphs = DouyinVideoNote.paragraphs(from: [
                .init(seconds: 0, endSeconds: 2, text: "第一句。"),
                .init(seconds: 2, endSeconds: 4, text: "第二句。"),
                .init(seconds: 10, endSeconds: 19, text: "第三句不概括。"),
                .init(seconds: 40, endSeconds: 42, text: "结尾保留。")
            ])
            TestCase.expectEqual(paragraphs.map(\.text), ["第一句。第二句。", "第三句不概括。", "结尾保留。"])
            TestCase.expectEqual(paragraphs.map(\.seconds), [0, 10, 40])
            TestCase.expectEqual(DouyinVideoNote.timeLabel(3661), "1:01:01")
        }
    }
}
