import Foundation

/// Uses a standards-complete Safari identifier only for public WeChat article pages. WebKit's
/// default identifier omits the Safari product token, which WeChat currently redirects to its
/// environment-verification page instead of returning the public article document.
public enum WebCaptureUserAgentPolicy {
    private static let macOSSafariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    private static let macOSChromeUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

    public static func customUserAgent(for url: URL) -> String? {
        if isPublicWeChatArticleURL(url) { return macOSSafariUserAgent }
        if CanvasReportCapturePolicy.requiresLayoutHostBeforeLoading(url) {
            return macOSChromeUserAgent
        }
        return nil
    }

    /// WeChat has proven more reliable when the same Nexus-owned WebKit session makes the
    /// request. A preceding URLSession request can receive a different response and turn a
    /// previously working capture into a fallback link-only save.
    public static func shouldFetchStaticDocument(for _: URL) -> Bool {
        false
    }

    /// WeChat's rich-media document may omit its gallery while its WebKit view is detached.
    /// Attach the same Nexus-owned view to a short-lived window *before* navigation so layout,
    /// lazy-media registration and DOM capture all happen in one session.
    public static func requiresVisibleRenderHostBeforeLoading(for url: URL) -> Bool {
        isPublicWeChatArticleURL(url)
    }

    /// A visible retry is restricted to WeChat because its public pages can reject or defer
    /// content in a zero-sized background view. Other publishers retain the normal quiet path.
    public static func shouldPresentVisibleFallback(for url: URL) -> Bool {
        requiresVisibleRenderHostBeforeLoading(for: url)
    }

    private static func isPublicWeChatArticleURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "mp.weixin.qq.com"
    }
}
