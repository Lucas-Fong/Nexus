import Foundation
import JavaScriptCore
import NotchUsageCore

@MainActor
enum WorkspacePasteTests {
    static func run() {
        TestCase.run("粘贴分流：从完整分享文字识别抖音，优先于剪贴板其他格式") {
            let text = #"5.35 复制打开抖音，看看【作者的作品】一段视频 https\://v.douyin.com/sample-12/ :0pm 07/14"#
            let paste = WorkspacePasteIntent.resolve(rawText: text) {
                .httpsURL(URL(string: "https://example.com")!)
            }
            TestCase.expectEqual(paste, .douyin(text))
            TestCase.expectEqual(paste?.route, .douyin)
            let typedURL = URL(string: "https://www.douyin.com/video/1234567890")!
            TestCase.expectEqual(
                WorkspacePasteIntent.resolve(rawText: nil) { .httpsURL(typedURL) },
                .douyin(typedURL.absoluteString)
            )
        }

        TestCase.run("粘贴分流：从小红书分享文案提取唯一的笔记链接") {
            let text = #"测试笔记：周末读书分享... https\://xhslink.com/o/Sample123 复制口令，直达【小红书】阅读好文\~"#
            let url = URL(string: "https://xhslink.com/o/Sample123")!
            let paste = WorkspacePasteIntent.resolve(rawText: text) { .text(text) }
            TestCase.expectEqual(paste, .content(.httpsURL(url)))
            TestCase.expectEqual(paste?.route, .collection)
            TestCase.expectEqual(
                XiaohongshuNoteLink.parse("笔记 http://xhslink.com/a/AbCdEf，复制打开小红书")?.absoluteString,
                "https://xhslink.com/a/AbCdEf"
            )
            TestCase.expectEqual(
                XiaohongshuNoteLink.parse(#"分享 https://www.xiaohongshu.com/explore/0123456789abcdef01234567?xsec_token=abc%3D\&xsec_source=app_share"#)?.absoluteString,
                "https://www.xiaohongshu.com/explore/0123456789abcdef01234567?xsec_token=abc%3D&xsec_source=app_share"
            )
        }

        TestCase.run("粘贴分流：不从混合链接或仿冒小红书地址中提取笔记") {
            for text in [
                "文案 https://xhslink.com/o/abc 和 https://example.com",
                "文案 https://xhslink.com.example.net/o/abc",
                "文案 https://xhslink.com@sample.org/o/abc",
                "文案 https://www.xiaohongshu.com/login"
            ] {
                TestCase.expectEqual(
                    WorkspacePasteIntent.resolve(rawText: text) { .text(text) },
                    .content(.text(text))
                )
            }
        }

        TestCase.run("小红书采集：只提取目标笔记的正文及全部声明配图") {
            let noteID = "0123456789abcdef01234567"
            let sourceURL = URL(string: "https://xhslink.com/o/Sample123")!
            let noteURL = URL(string: "https://www.xiaohongshu.com/discovery/item/\(noteID)")!
            let context = JSContext()!
            let payload = context.evaluateScript("""
            const window = { __INITIAL_STATE__: { note: { noteDetailMap: {
              unrelated: { note: { title: '推荐笔记' } },
              '\(noteID)': { note: {
                noteId: '\(noteID)', title: '图文笔记', desc: '首段\\n\\n第二段 #标签',
                user: { nickname: '作者' }, time: 1797138369000,
                imageList: [
                  { urlDefault: 'http://sns-webpic-qc.xhscdn.com/one.webp' },
                  { infoList: [{ imageScene: 'WB_DFT', url: 'https://sns-webpic-qc.xhscdn.com/two.webp' }] }
                ]
              } }
            } } } };
            (function(noteID) {
            \(XiaohongshuNoteCapture.javaScript)
            })('\(noteID)');
            """)?.toDictionary() as? [String: Any]
            let article = XiaohongshuNoteCapture.article(from: payload, noteURL: noteURL, sourceURL: sourceURL)
            TestCase.expectEqual(article?.metadata.sourceURL, sourceURL)
            TestCase.expectEqual(article?.metadata.title, "图文笔记")
            TestCase.expectEqual(article?.metadata.author, "作者")
            TestCase.expectEqual(article?.nodes, [
                .paragraph("首段"),
                .paragraph("第二段 #标签"),
                .image(sourceURL: URL(string: "https://sns-webpic-qc.xhscdn.com/one.webp")!, alt: nil),
                .image(sourceURL: URL(string: "https://sns-webpic-qc.xhscdn.com/two.webp")!, alt: nil)
            ])
            let otherNote = URL(string: "https://www.xiaohongshu.com/explore/000000000000000000000000")!
            TestCase.expectNil(XiaohongshuNoteCapture.article(from: payload, noteURL: otherNote, sourceURL: sourceURL))
            var incomplete = payload
            incomplete?["images"] = ["https://sns-webpic-qc.xhscdn.com/one.webp", ""]
            TestCase.expectNil(XiaohongshuNoteCapture.article(from: incomplete, noteURL: noteURL, sourceURL: sourceURL))
        }

        TestCase.run("小红书采集：登录跳转后仍绑定原笔记") {
            var login = URLComponents(string: "https://www.xiaohongshu.com/login")!
            login.queryItems = [.init(
                name: "redirectPath", value: "http://www.xiaohongshu.com/discovery/item/0123456789abcdef01234567"
            )]
            TestCase.expectEqual(XiaohongshuNoteLink.loginDestinationNoteID(in: login.url!), "0123456789abcdef01234567")
            login.host = "login.example.org"
            TestCase.expectNil(XiaohongshuNoteLink.loginDestinationNoteID(in: login.url!))
        }

        TestCase.run("粘贴分流：普通链接走收藏，文本和图片走待办") {
            let website = URL(string: "https://example.com/article")!
            TestCase.expectEqual(WorkspacePasteIntent.resolve(rawText: nil) { .httpsURL(website) }?.route, .collection)
            TestCase.expectEqual(WorkspacePasteIntent.resolve(rawText: "记得看稿") { .text("记得看稿") }?.route, .tasks)
            TestCase.expectEqual(WorkspacePasteIntent.resolve(rawText: nil) { .images([Data([1, 2])]) }?.route, .tasks)
            TestCase.expectNil(WorkspacePasteIntent.resolve(rawText: nil) { nil })
        }

        TestCase.run("粘贴分流：三个开关独立保存，旧配置默认开启") {
            var workspace = PopupWorkspacePreferences()
            let base = try JSONEncoder().encode(workspace)
            var legacy = try JSONSerialization.jsonObject(with: base) as! [String: Any]
            legacy.removeValue(forKey: "pasteRouting")
            let old = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: JSONSerialization.data(withJSONObject: legacy))
            TestCase.expectEqual(WorkspacePasteRoute.allCases.allSatisfy { old.pasteRouting[$0] }, true)
            workspace.pasteRouting[.douyin] = false
            let reloaded = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: JSONEncoder().encode(workspace))
            let link = "https://v.douyin.com/example/"
            let intent = WorkspacePasteIntent.resolve(rawText: link) { .text(link) }
            TestCase.expectEqual(intent?.route, .douyin)
            TestCase.expectEqual(reloaded.pasteRouting[.douyin], false)
            TestCase.expectEqual(reloaded.pasteRouting[.collection], true)
            TestCase.expectEqual(reloaded.pasteRouting[.tasks], true)
            TestCase.expectEqual(reloaded.webCollectionEnabled, workspace.webCollectionEnabled)
        }
    }
}
