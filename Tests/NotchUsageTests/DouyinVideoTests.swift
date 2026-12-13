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

        TestCase.run("抖音转录：从个人页弹出的收藏作品提取视频直链") {
            let modal = "https://www.douyin.com/user/self?from_tab_name=main&modal_id=7702846766564146063&showTab=favorite_collection"
            let expected = "https://www.douyin.com/video/7702846766564146063"
            TestCase.expectEqual(DouyinVideoLink.parse(modal)?.absoluteString, expected)
            TestCase.expectEqual(
                DouyinVideoLink.parse(modal.replacingOccurrences(of: "&", with: #"\&"#))?.absoluteString, expected
            )
            TestCase.expectEqual(WorkspacePasteIntent.resolve(rawText: modal, readIncoming: { nil }), .douyin(modal))
            TestCase.expectEqual(
                DouyinVideoLink.parse("https://www.douyin.com/user/MS4wLjAB?modal_id=7702846766564146063")?.absoluteString,
                expected
            )
            TestCase.expectNil(DouyinVideoLink.parse("https://www.douyin.com/user/self?modal_id=abc"))
            TestCase.expectNil(DouyinVideoLink.parse(modal + "&modal_id=7716073331531177960"))
            TestCase.expectNil(DouyinVideoLink.parse(modal.replacingOccurrences(of: "www.douyin.com", with: "douyin.com.example.org")))
            TestCase.expectNil(DouyinVideoLink.parse(modal.replacingOccurrences(of: "/user/self", with: "/login")))
        }

        TestCase.run("抖音转录：只接受官方播放器返回的 HTTPS 视频域名") {
            let host = "v5-dy-ov-experiment.zjcdn.com"
            TestCase.expectEqual(DouyinVideoLink.isPublicVideoURL(URL(string: "https://\(host)/video/tos/test.mp4")!), true)
            TestCase.expectEqual(DouyinVideoLink.isPublicVideoURL(URL(string: "https://v3.douyinvod.com/video")!), true)
            for address in [
                "http://\(host)/video", "https://\(host):8443/video", "https://demo@\(host)/video",
                "https://\(host).example.org/video", "https://unrelated.zjcdn.com/video"
            ] {
                TestCase.expectEqual(DouyinVideoLink.isPublicVideoURL(URL(string: address)!), false)
            }
        }

        TestCase.run("抖音转录：使用作品标题，保留原文标点并去掉平台后缀和话题") {
            TestCase.expectEqual(
                DouyinVideoLink.workTitle("为什么练不壮，却能变强 #力量训练 #健身干货 - 抖音"),
                "为什么练不壮，却能变强"
            )
            TestCase.expectEqual(DouyinVideoLink.workTitle("#健身"), "#健身")
            TestCase.expectNil(DouyinVideoLink.workTitle("抖音 - 记录美好生活"))
        }

        TestCase.run("抖音转录：预览底栏仅显示时长和截图数量") {
            let video = DouyinVideoNote(
                title: "视频", sourceURL: nil, duration: 169, transcript: [],
                frames: [.init(seconds: 15, jpeg: Data())], speechMode: .qwenAudioFlash
            )
            let audio = DouyinVideoNote(
                title: "音频", sourceURL: nil, duration: 12, transcript: [], frames: [], speechMode: .mandarin
            )
            TestCase.expectEqual(video.previewDetails, "02:49 · 1 张截图")
            TestCase.expectEqual(audio.previewDetails, "00:12")
        }

        TestCase.run("抖音收藏：修改收藏标题时保留原封面") {
            let coverJPEG = Data([0xff, 0xd8, 0xff, 0xd9])
            let note = DouyinVideoNote(
                title: "原视频", sourceURL: nil, duration: 12, transcript: [],
                frames: [], coverJPEG: coverJPEG
            )
            let edited = note.withTitle("新标题")
            TestCase.expectEqual(edited.title, "新标题")
            TestCase.expectEqual(edited.coverJPEG, coverJPEG)
        }

        TestCase.run("抖音转录：跟随句末标点和时间分句，保留原话") {
            let paragraphs = DouyinVideoNote.paragraphs(from: [
                .init(seconds: 0, endSeconds: 1, text: "第一句，"),
                .init(seconds: 1, endSeconds: 2, text: "仍在同一句。下一"),
                .init(seconds: 2, endSeconds: 4, text: "句结束？"),
                .init(seconds: 10, endSeconds: 19, text: "保留 2.5 公斤"),
                .init(seconds: 40, endSeconds: 42, text: "结尾保留")
            ])
            TestCase.expectEqual(paragraphs.map(\.text), ["第一句，仍在同一句。", "下一句结束？", "保留 2.5 公斤。", "结尾保留。"])
            TestCase.expectEqual(paragraphs.map(\.seconds), [0, 1, 10, 40])
            TestCase.expectEqual(DouyinVideoNote.timeLabel(3661), "1:01:01")
        }

        TestCase.run("抖音转录：跟实际语音匹配，保留云端文字和已有时间戳") {
            let note: [DouyinTranscriptSegment] = [
                .init(seconds: 0, endSeconds: 2, text: "为什么 reject 是拒绝？"),
                .init(seconds: 0, endSeconds: 12, text: "再看 project 是什么意思。", hasTimecode: false),
                .init(seconds: 0, endSeconds: 12, text: "这句没有对应的语音。", hasTimecode: false),
                .init(seconds: 0, endSeconds: 12, text: "最后我们讲新的例子。", hasTimecode: false)
            ]
            let reference: [DouyinTranscriptSegment] = [
                .init(seconds: 0, endSeconds: 2, text: "为什么 React 是拒绝"),
                .init(seconds: 4.1, endSeconds: 6, text: "再看 Project 是什么意思"),
                .init(seconds: 9.3, endSeconds: 11, text: "最后我们讲新的例子")
            ]
            let aligned = DouyinTranscriptAlignment.fillMissingTimes(in: note, using: reference)
            TestCase.expectEqual(aligned.map(\.text), note.map(\.text))
            TestCase.expectEqual(aligned.map(\.timeLabel), ["00:00", "00:04", nil, "00:09"])
            TestCase.expectEqual(aligned[1].seconds, 4.1)
        }

        TestCase.run("抖音英文转录：逐句分段，保留称谓和小数") {
            let paragraphs = DouyinVideoNote.paragraphs(from: [
                .init(seconds: 0, endSeconds: 2, text: "Dr. Smith used version 3.14. "),
                .init(seconds: 2, endSeconds: 4, text: "The next sentence starts here")
            ], english: true)
            TestCase.expectEqual(paragraphs.map(\.text), ["Dr. Smith used version 3.14.", "The next sentence starts here."])
            TestCase.expectEqual(paragraphs.map(\.seconds), [0, 2])
        }
    }
}
