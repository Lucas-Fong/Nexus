import Foundation
import NotchUsageCore

@MainActor
enum WebCaptureUserAgentPolicyTests {
    static func run() {
        TestCase.run("网页捕捉 UA：公众号使用完整 macOS Safari 标识") {
            let weChatArticle = URL(string: "https://mp.weixin.qq.com/s/zXZCXR9GuHa6iLrAnCma2A")!

            TestCase.expectEqual(
                WebCaptureUserAgentPolicy.customUserAgent(for: weChatArticle),
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
            )
        }

        TestCase.run("网页捕捉 UA：其他站点保留 WebKit 默认标识") {
            let ordinaryArticle = URL(string: "https://example.com/article")!

            TestCase.expectEqual(WebCaptureUserAgentPolicy.customUserAgent(for: ordinaryArticle), nil)
        }

        TestCase.run("网页捕捉 UA：发现报告阅读器使用公开桌面 Chrome 标识") {
            let report = URL(string: "https://www.fxbaogao.com/view?id=5565721")!

            TestCase.expectEqual(
                WebCaptureUserAgentPolicy.customUserAgent(for: report),
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
            )
        }

        TestCase.run("网页捕捉：公众号不经静态预取，保留 Nexus WebKit 会话") {
            let weChatArticle = URL(string: "https://mp.weixin.qq.com/s/zXZCXR9GuHa6iLrAnCma2A")!
            let ordinaryArticle = URL(string: "https://example.com/article")!

            TestCase.expectEqual(WebCaptureUserAgentPolicy.shouldFetchStaticDocument(for: weChatArticle), false)
            TestCase.expectEqual(WebCaptureUserAgentPolicy.shouldFetchStaticDocument(for: ordinaryArticle), false)
        }

        TestCase.run("网页捕捉：仅公众号失败后允许打开 Nexus 可见解析窗口") {
            let weChatArticle = URL(string: "https://mp.weixin.qq.com/s/zXZCXR9GuHa6iLrAnCma2A")!
            let ordinaryArticle = URL(string: "https://example.com/article")!

            TestCase.expectEqual(
                WebCaptureUserAgentPolicy.shouldPresentVisibleFallback(for: weChatArticle),
                true
            )
            TestCase.expectEqual(
                WebCaptureUserAgentPolicy.shouldPresentVisibleFallback(for: ordinaryArticle),
                false
            )
        }

        TestCase.run("网页捕捉：公众号在加载前就挂载 Nexus 可渲染窗口") {
            let weChatArticle = URL(string: "https://mp.weixin.qq.com/s/zXZCXR9GuHa6iLrAnCma2A")!
            let ordinaryArticle = URL(string: "https://example.com/article")!

            TestCase.expectEqual(
                WebCaptureUserAgentPolicy.requiresVisibleRenderHostBeforeLoading(for: weChatArticle),
                true
            )
            TestCase.expectEqual(
                WebCaptureUserAgentPolicy.requiresVisibleRenderHostBeforeLoading(for: ordinaryArticle),
                false
            )
        }

        TestCase.run("网页捕捉：公众号静态响应仅接受带正文根的成功页面") {
            TestCase.expectEqual(
                WebCaptureStaticDocumentPolicy.accepts(
                    statusCode: 200,
                    html: "<html><section id=\"js_content\">正文</section></html>"
                ),
                true
            )
            TestCase.expectEqual(
                WebCaptureStaticDocumentPolicy.accepts(
                    statusCode: 200,
                    html: "<html><body>环境异常</body></html>"
                ),
                false
            )
            TestCase.expectEqual(
                WebCaptureStaticDocumentPolicy.accepts(
                    statusCode: 403,
                    html: "<html><section id=\"js_content\">正文</section></html>"
                ),
                false
            )
        }

        TestCase.run("网页捕捉：静态公众号正文不执行网页自带脚本") {
            let document = """
            <html><head><script>document.body.innerHTML = '验证页'</script></head>
            <body><section id="js_content"><p>保留的正文</p></section><script src="https://example.com/page.js"></script></body></html>
            """

            let sanitized = WebCaptureStaticDocumentPolicy.scriptFreeDocument(from: document)

            TestCase.expectEqual(sanitized.contains("js_content"), true)
            TestCase.expectEqual(sanitized.contains("保留的正文"), true)
            TestCase.expectEqual(sanitized.contains("<script"), false)
            TestCase.expectEqual(sanitized.contains("page.js"), false)
        }
    }
}
