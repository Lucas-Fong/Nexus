import Foundation
import NotchUsageCore

@MainActor
enum CanvasReportCaptureTests {
    static func run() {
        TestCase.run("Canvas 报告：惰性首屏仍按阅读器总页数逐页计划") {
            let descriptor = CanvasReportDescriptor(
                pageCount: 68,
                initiallyRenderedCanvasPageCount: 2,
                hasScrollableViewer: true
            )

            TestCase.expectEqual(CanvasReportCapturePolicy.isEligible(descriptor), true)
            TestCase.expectEqual(CanvasReportCapturePolicy.pageNumbers(for: descriptor), Array(1...68))
        }

        TestCase.run("Canvas 报告：非分页画布和超出页数上限不进入截图模式") {
            TestCase.expectEqual(
                CanvasReportCapturePolicy.isEligible(
                    .init(pageCount: 1, initiallyRenderedCanvasPageCount: 1, hasScrollableViewer: false)
                ),
                false
            )
            TestCase.expectEqual(
                CanvasReportCapturePolicy.isEligible(
                    .init(pageCount: 201, initiallyRenderedCanvasPageCount: 1, hasScrollableViewer: true)
                ),
                false
            )
        }

        TestCase.run("Canvas 报告：已知阅读器在加载前获得真实 WebKit 布局") {
            let report = URL(string: "https://www.fxbaogao.com/view?id=5565721")!
            let ordinaryArticle = URL(string: "https://example.com/article")!

            TestCase.expectEqual(CanvasReportCapturePolicy.requiresLayoutHostBeforeLoading(report), true)
            TestCase.expectEqual(CanvasReportCapturePolicy.requiresLayoutHostBeforeLoading(ordinaryArticle), false)
        }

        TestCase.run("Canvas 报告：本地页图只在映射为图床地址后按页序写入") {
            let root = try CanvasCaptureAsset.makeBatchDirectory()
            defer { CanvasCaptureAsset.removeBatch(at: root) }
            let firstFile = root.appendingPathComponent("page-001.png")
            let secondFile = root.appendingPathComponent("page-002.png")
            try Data("first-page".utf8).write(to: firstFile)
            try Data("second-page".utf8).write(to: secondFile)
            guard let first = CanvasCaptureAsset(fileURL: firstFile, pageNumber: 1, allowedRoot: root),
                  let second = CanvasCaptureAsset(fileURL: secondFile, pageNumber: 2, allowedRoot: root),
                  let article = WebArticle.validated(
                    metadata: .init(title: "报告", sourceURL: URL(string: "https://example.com/report")!),
                    nodes: [.canvasPage(first), .canvasPage(second)]
                  ) else {
                throw CocoaError(.fileReadCorruptFile)
            }

            let firstHosted = URL(string: "https://images.example.net/report-001.png")!
            let secondHosted = URL(string: "https://images.example.net/report-002.png")!
            guard let hostedArticle = article.replacingImageURLs([
                firstFile: firstHosted,
                secondFile: secondHosted
            ]) else {
                throw CocoaError(.fileReadCorruptFile)
            }

            TestCase.expectEqual(
                hostedArticle.notionBlockBatches().flatMap { $0 },
                [
                    .image(externalURL: firstHosted, caption: "第 1 页"),
                    .image(externalURL: secondHosted, caption: "第 2 页")
                ]
            )
        }
    }
}
