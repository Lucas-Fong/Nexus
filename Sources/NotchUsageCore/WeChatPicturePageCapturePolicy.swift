import Foundation

/// Allows a WeChat image collection to be accepted only when the captured
/// document identifies the official article host and has multiple body images.
public enum WeChatPicturePageCapturePolicy {
    /// WeChat's share-media articles keep their visual carousel outside `#js_content`.
    /// This selector is deliberately narrow: it supplements only that page-top gallery and
    /// cannot widen extraction to arbitrary publisher chrome.
    public static let shareMediaImageSelector = "#page_top_area .share_media_swiper .share_media .swiper_item_img img"
    /// WebKit can receive a pared-down WeChat page-top template without the swiper wrapper.
    /// The fallback stays inside the same page-top boundary rather than inspecting arbitrary
    /// document images.
    public static let shareMediaFallbackImageSelector = "#page_top_area img"
    /// Picture-page content is virtualized by the WeChat swiper, while this public inline
    /// manifest lists every original slide before the UI chooses which nodes to instantiate.
    /// It is intentionally used only for the official WeChat host.
    public static let picturePageManifestJavaScriptExpression = "globalThis.cgiDataNew?.picture_page_info_list"
    public static let picturePageManifestURLKey = "cdn_url"

    public static let minimumPictureCount = 2

    public static func isEligible(host: String?, pictureCount: Int) -> Bool {
        shouldCaptureShareMedia(host: host) && pictureCount >= minimumPictureCount
    }

    public static func shouldCaptureShareMedia(host: String?) -> Bool {
        host?.lowercased() == "mp.weixin.qq.com"
    }
}
