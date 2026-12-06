import AppKit
import Foundation
import NotchUsageCore
import WebKit

enum CanvasReportCaptureSessionError: Error {
    case invalidReader
    case pageDidNotRender(Int)
    case snapshotFailed(Int)
    case invalidArticle
}

@MainActor
final class CanvasReportCaptureSession {
    struct Inspection {
        let descriptor: CanvasReportDescriptor?
        let title: String
        let bodyPreview: String
    }

    private var captureWindow: NSWindow?
    private var batchDirectory: URL?

    static func inspection(from value: Any?) -> Inspection {
        guard let payload = value as? [String: Any] else {
            return .init(descriptor: nil, title: "", bodyPreview: "")
        }
        let title = (payload["title"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyPreview = (payload["bodyPreview"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pageCount = payload["pageCount"] as? Int,
              let canvasCount = payload["canvasCount"] as? Int,
              let scrollable = payload["scrollable"] as? Bool else {
            return .init(descriptor: nil, title: title, bodyPreview: bodyPreview)
        }
        return .init(
            descriptor: .init(
                pageCount: pageCount,
                initiallyRenderedCanvasPageCount: canvasCount,
                hasScrollableViewer: scrollable
            ),
            title: title,
            bodyPreview: bodyPreview
        )
    }

    func capture(
        in webView: WKWebView,
        descriptor: CanvasReportDescriptor,
        metadata: WebArticleMetadata
    ) async throws -> WebArticle {
        guard CanvasReportCapturePolicy.isEligible(descriptor) else {
            throw CanvasReportCaptureSessionError.invalidReader
        }
        let pageNumbers = CanvasReportCapturePolicy.pageNumbers(for: descriptor)
        let directory = try CanvasCaptureAsset.makeBatchDirectory()
        batchDirectory = directory
        var succeeded = false
        defer {
            closeCaptureWindow()
            if !succeeded { CanvasCaptureAsset.removeBatch(at: directory) }
            batchDirectory = nil
        }

        if captureWindow == nil {
            presentCaptureWindow(containing: webView, pageCount: pageNumbers.count)
        }
        var assets: [CanvasCaptureAsset] = []
        assets.reserveCapacity(pageNumbers.count)
        for pageNumber in pageNumbers {
            try Task.checkCancellation()
            captureWindow?.title = "Nexus 正在抓取报告（\(pageNumber)/\(pageNumbers.count)）"
            let plan = try await prepareCanvasPage(pageNumber, in: webView)
            let image = try await snapshot(webView, rect: plan.rect, pixelWidth: plan.pixelWidth)
            let destination = directory.appendingPathComponent(
                String(format: "page-%03d.png", pageNumber)
            )
            try writePNG(image, to: destination, pageNumber: pageNumber)
            guard let asset = CanvasCaptureAsset(
                fileURL: destination,
                pageNumber: pageNumber,
                allowedRoot: directory
            ) else {
                throw CanvasReportCaptureSessionError.snapshotFailed(pageNumber)
            }
            assets.append(asset)
        }

        guard assets.count == pageNumbers.count,
              let article = WebArticle.validated(
                metadata: metadata,
                nodes: assets.map(WebArticleNode.canvasPage)
              ) else {
            throw CanvasReportCaptureSessionError.invalidArticle
        }
        succeeded = true
        return article
    }

    func cancel() {
        closeCaptureWindow()
        if let batchDirectory { CanvasCaptureAsset.removeBatch(at: batchDirectory) }
        batchDirectory = nil
    }

    /// A PDF-style reader may create its page nodes before WebKit lays out the canvases.
    /// Put the Nexus-owned view in a real window first, then let the caller re-inspect it.
    func prepareReaderForRender(in webView: WKWebView, pageCount: Int) {
        guard captureWindow == nil else { return }
        presentCaptureWindow(containing: webView, pageCount: pageCount)
    }

    func preparePotentialReaderForLoad(in webView: WKWebView) {
        guard captureWindow == nil else { return }
        presentCaptureWindow(containing: webView, pageCount: nil)
    }

    private func presentCaptureWindow(containing webView: WKWebView, pageCount: Int?) {
        let contentRect = NSRect(x: 0, y: 0, width: 1_400, height: 1_080)
        webView.frame = contentRect
        let window = NSPanel(
            contentRect: contentRect,
            styleMask: [.titled, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.title = pageCount.map { "Nexus 正在抓取报告（0/\($0)）" }
            ?? "Nexus 正在加载报告阅读器"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.contentView = webView
        window.orderFrontRegardless()
        captureWindow = window
    }

    private func closeCaptureWindow() {
        captureWindow?.contentView = nil
        captureWindow?.orderOut(nil)
        captureWindow?.close()
        captureWindow = nil
    }

    private func prepareCanvasPage(_ pageNumber: Int, in webView: WKWebView) async throws -> CanvasPagePlan {
        try await withCheckedThrowingContinuation { continuation in
            webView.callAsyncJavaScript(
                Self.preparePageScript,
                arguments: ["pageNumber": pageNumber],
                in: nil,
                in: .page
            ) { result in
                switch result {
                case let .success(value):
                    guard let payload = value as? [String: Any],
                          let x = payload["x"] as? Double,
                          let y = payload["y"] as? Double,
                          let width = payload["width"] as? Double,
                          let height = payload["height"] as? Double,
                          let pixelWidth = payload["pixelWidth"] as? Int,
                          width > 0,
                          height > 0,
                          pixelWidth > 0 else {
                        continuation.resume(throwing: CanvasReportCaptureSessionError.pageDidNotRender(pageNumber))
                        return
                    }
                    continuation.resume(
                        returning: .init(
                            rect: .init(x: x, y: y, width: width, height: height),
                            pixelWidth: pixelWidth
                        )
                    )
                case let .failure(error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func snapshot(_ webView: WKWebView, rect: NSRect, pixelWidth: Int) async throws -> NSImage {
        let configuration = WKSnapshotConfiguration()
        configuration.rect = rect
        configuration.afterScreenUpdates = true
        configuration.snapshotWidth = NSNumber(value: pixelWidth)
        return try await withCheckedThrowingContinuation { continuation in
            webView.takeSnapshot(with: configuration) { image, error in
                if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: error ?? CanvasReportCaptureSessionError.snapshotFailed(0))
                }
            }
        }
    }

    private func writePNG(_ image: NSImage, to url: URL, pageNumber: Int) throws {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]),
              !data.isEmpty else {
            throw CanvasReportCaptureSessionError.snapshotFailed(pageNumber)
        }
        try data.write(to: url, options: .atomic)
    }

    private struct CanvasPagePlan {
        let rect: NSRect
        let pixelWidth: Int
    }

    static let inspectionScript = """
    (() => {
      const viewer = document.querySelector('\(CanvasReportCapturePolicy.viewerContainerSelector)');
      const pages = Array.from(document.querySelectorAll('\(CanvasReportCapturePolicy.pageSelector)'));
      const canvases = document.querySelectorAll('\(CanvasReportCapturePolicy.canvasSelector)').length;
      return {
        pageCount: pages.length,
        canvasCount: canvases,
        scrollable: Boolean(viewer && viewer.scrollHeight > viewer.clientHeight),
        title: String(document.querySelector("meta[property='og:title']")?.getAttribute('content') || document.title || '').trim()
        ,bodyPreview: String(document.body?.innerText || '').replace(/\\s+/g, ' ').slice(0, 240)
      };
    })()
    """

    static let preparePageScript = """
    async (pageNumber) => {
      const viewer = document.querySelector('\(CanvasReportCapturePolicy.viewerContainerSelector)');
      const page = document.querySelector('\(CanvasReportCapturePolicy.pageSelector)[data-page-number="' + pageNumber + '"]');
      if (!viewer || !page) throw new Error('canvas-page-missing');
      viewer.scrollTop = Math.max(0, page.offsetTop - Math.max(0, (viewer.clientHeight - page.clientHeight) / 2));
      const pause = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds));
      for (let attempt = 0; attempt < 40; attempt += 1) {
        await new Promise(requestAnimationFrame);
        await pause(125);
        const canvas = page.querySelector(':scope > .canvasWrapper > canvas');
        const rect = canvas?.getBoundingClientRect();
        if (canvas && rect && canvas.width > 0 && canvas.height > 0 && rect.width > 0 && rect.height > 0 && rect.top >= 0 && rect.bottom <= window.innerHeight) {
          return {x: rect.x, y: rect.y, width: rect.width, height: rect.height, pixelWidth: canvas.width};
        }
      }
      throw new Error('canvas-page-not-rendered');
    }
    """
}
