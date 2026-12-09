import Foundation
import JavaScriptCore
import NotchUsageCore

@MainActor
enum WebCaptureVerificationPagePolicyTests {
    static func run() {
        TestCase.run("WebKit 公众号验证检测向原生窗口传回布尔值") {
            let context = JSContext()!
            let script = """
            const document = {
              body: {innerText: '环境异常，完成验证后即可继续访问'},
              querySelectorAll: () => [],
            };
            (function () {
            \(WebCaptureVerificationPagePolicy.javaScriptInspectionBody)
            })();
            """
            TestCase.expectEqual(context.evaluateScript(script)?.toBool(), true)
        }

        TestCase.run("网页捕捉：微信环境异常页必须进入可见验证回退") {
            TestCase.expectEqual(
                WebCaptureVerificationPagePolicy.isVerificationInterstitial(
                    pageDescriptors: "rich_media_content",
                    pageText: "环境异常，完成验证后即可继续访问"
                ),
                true
            )
        }

        TestCase.run("网页捕捉：正常文章不能被误判为验证页") {
            TestCase.expectEqual(
                WebCaptureVerificationPagePolicy.isVerificationInterstitial(
                    pageDescriptors: "article rich_media_content",
                    pageText: "这是一篇正文完整的文章，解释了产品设计、团队协作与长期积累。"
                ),
                false
            )
        }
    }
}
