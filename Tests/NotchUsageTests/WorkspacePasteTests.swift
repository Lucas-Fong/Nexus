import Foundation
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
