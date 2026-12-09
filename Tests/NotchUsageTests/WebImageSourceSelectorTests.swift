import Foundation
import NotchUsageCore

@MainActor
enum WebImageSourceSelectorTests {
    static func run() {
        TestCase.run("网页图片地址：占位图时使用公众号惰性加载地址") {
            TestCase.expectEqual(
                WebImageSourceSelector.firstPublicHTTPS([
                    "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP",
                    "https://mmbiz.qpic.cn/mmbiz_png/example/640?wx_fmt=png",
                    ""
                ]),
                "https://mmbiz.qpic.cn/mmbiz_png/example/640?wx_fmt=png"
            )
        }

        TestCase.run("网页图片地址：已加载的 HTTPS 图片优先于惰性加载候选") {
            TestCase.expectEqual(
                WebImageSourceSelector.firstPublicHTTPS([
                    "https://mmbiz.qpic.cn/mmbiz_png/example/current?wx_fmt=jpeg",
                    "https://mmbiz.qpic.cn/mmbiz_png/example/lazy?wx_fmt=jpeg"
                ]),
                "https://mmbiz.qpic.cn/mmbiz_png/example/current?wx_fmt=jpeg"
            )
        }

        TestCase.run("网页图片地址：不接受数据地址和非 HTTPS 地址") {
            TestCase.expectNil(
                WebImageSourceSelector.firstPublicHTTPS([
                    "data:image/png;base64,abc",
                    "http://mmbiz.qpic.cn/mmbiz_png/example/640",
                    "javascript:alert(1)"
                ])
            )
        }

        TestCase.run("网页图片地址：从惰性加载的 srcset 选择 HTTPS 图片") {
            TestCase.expectEqual(
                WebImageSourceSelector.firstPublicHTTPS([
                    "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP",
                    "https://mmbiz.qpic.cn/mmbiz_png/example/640?wx_fmt=png 640w, https://mmbiz.qpic.cn/mmbiz_png/example/1280?wx_fmt=png 1280w"
                ]),
                "https://mmbiz.qpic.cn/mmbiz_png/example/640?wx_fmt=png"
            )
        }

        TestCase.run("网页图片地址：保留 CDN 变换参数中的逗号") {
            let original = "https://img.36krcdn.com/article.jpg?x-oss-process=image/resize,w_800/format,jpg"
            TestCase.expectEqual(WebImageSourceSelector.firstPublicHTTPS([original]), original)
            TestCase.expectEqual(
                WebImageSourceSelector.firstPublicHTTPS(["\(original) 800w, https://img.36krcdn.com/large.jpg 1600w"]),
                original
            )
        }

        TestCase.run("网页图片地址：延迟加载字段覆盖公众号的 srcset 与原图地址") {
            TestCase.expectEqual(
                WebImageSourceSelector.lazyLoadAttributeNames.contains("data-srcset"),
                true
            )
            TestCase.expectEqual(
                WebImageSourceSelector.lazyLoadAttributeNames.contains("data-croporisrc"),
                true
            )
        }

        TestCase.run("网页图片地址：提取富文本内联背景图") {
            TestCase.expectEqual(
                WebImageSourceSelector.publicHTTPSURLs(
                    inCSSBackground: "background-image: url('https://mmbiz.qpic.cn/mmbiz_png/example/poster?wx_fmt=png')"
                ),
                ["https://mmbiz.qpic.cn/mmbiz_png/example/poster?wx_fmt=png"]
            )
        }

        TestCase.run("网页图片地址：跳过一像素追踪图") {
            TestCase.expectEqual(
                WebImageSourceSelector.isTrackingPixel(width: 1, height: 1),
                true
            )
            TestCase.expectEqual(
                WebImageSourceSelector.isTrackingPixel(width: 1, height: 640),
                false
            )
            TestCase.expectEqual(
                WebImageSourceSelector.isTrackingPixel(width: nil, height: nil),
                false
            )
            TestCase.expectEqual(
                WebImageSourceSelector.shouldDiscardTrackingPixel(
                    width: 1,
                    height: 1,
                    hasDeclaredPublicSource: false
                ),
                true
            )
            TestCase.expectEqual(
                WebImageSourceSelector.shouldDiscardTrackingPixel(
                    width: 1,
                    height: 1,
                    hasDeclaredPublicSource: true
                ),
                false
            )
        }
    }
}
