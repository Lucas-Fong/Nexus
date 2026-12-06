import Foundation
import NotchUsageCore

@MainActor
enum WebCaptureRenderViewportTests {
    static func run() {
        TestCase.run("网页捕捉视口：后台渲染使用有效桌面尺寸") {
            TestCase.expectEqual(WebCaptureRenderViewport.width >= 1_024, true)
            TestCase.expectEqual(WebCaptureRenderViewport.height >= 768, true)
        }
    }
}
