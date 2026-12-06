import CoreGraphics

/// A detached `WKWebView` still needs a concrete layout size. Some responsive publishers do not
/// instantiate article media (notably carousels) when the WebKit view's frame is zero.
public enum WebCaptureRenderViewport {
    public static let width: CGFloat = 1_280
    public static let height: CGFloat = 1_200
}
