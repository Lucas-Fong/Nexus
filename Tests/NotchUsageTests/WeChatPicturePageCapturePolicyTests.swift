import Foundation
import NotchUsageCore

@MainActor
enum WeChatPicturePageCapturePolicyTests {
    static func run() {
        TestCase.run("公众号图文页：两个以上正文图片可作为完整收藏") {
            TestCase.expectEqual(
                WeChatPicturePageCapturePolicy.isEligible(
                    host: "mp.weixin.qq.com",
                    pictureCount: 2
                ),
                true
            )
        }

        TestCase.run("公众号图文页：单张封面或其他站点不触发图文页兜底") {
            TestCase.expectEqual(
                WeChatPicturePageCapturePolicy.isEligible(
                    host: "mp.weixin.qq.com",
                    pictureCount: 1
                ),
                false
            )
            TestCase.expectEqual(
                WeChatPicturePageCapturePolicy.isEligible(
                    host: "www.example.com",
                    pictureCount: 8
                ),
                false
            )
        }

        TestCase.run("公众号图文页：页面顶部轮播图仅限公众号文章补充") {
            TestCase.expectEqual(
                WeChatPicturePageCapturePolicy.shouldCaptureShareMedia(host: "mp.weixin.qq.com"),
                true
            )
            TestCase.expectEqual(
                WeChatPicturePageCapturePolicy.shouldCaptureShareMedia(host: "www.example.com"),
                false
            )
            TestCase.expectEqual(
                WeChatPicturePageCapturePolicy.shareMediaImageSelector,
                "#page_top_area .share_media_swiper .share_media .swiper_item_img img"
            )
            TestCase.expectEqual(
                WeChatPicturePageCapturePolicy.shareMediaFallbackImageSelector,
                "#page_top_area img"
            )
        }

        TestCase.run("公众号图集页：优先读取页面自带的完整图集清单") {
            TestCase.expectEqual(
                WeChatPicturePageCapturePolicy.picturePageManifestJavaScriptExpression,
                "globalThis.cgiDataNew?.picture_page_info_list"
            )
            TestCase.expectEqual(
                WeChatPicturePageCapturePolicy.picturePageManifestURLKey,
                "cdn_url"
            )
        }

    }
}
