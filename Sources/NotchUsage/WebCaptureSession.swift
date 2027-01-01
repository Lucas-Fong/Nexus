import AppKit
import Foundation
import NotchUsageCore
import WebKit

enum WebCaptureSessionError: Error {
    case invalidURL
    case alreadyCapturing
    case loadFailed(String)
    case invalidArticle(String)
    case captureFailed(WebCaptureFailureStage)
    case xiaohongshuLoginRequired
}

/// A Nexus-owned WebKit session. It never reads browser profiles, cookies, history or selection;
/// any cookies created by explicit login remain inside this app's own WebsiteDataStore.
@MainActor
final class WebCaptureSession: NSObject, WKNavigationDelegate, NSWindowDelegate {
    private let dataStore: WKWebsiteDataStore
    private var activeWebView: WKWebView?
    private var captureContinuation: CheckedContinuation<WebArticle, Error>?
    private var originalCaptureURL: URL?
    private var pendingCaptureURLs: [URL] = []
    private var captureTimeoutWorkItem: DispatchWorkItem?
    private var staticDocumentTask: Task<Void, Never>?
    private var staticDocumentFailureStage: WebCaptureFailureStage?
    private var canvasCaptureSession: CanvasReportCaptureSession?
    private var canvasCaptureTask: Task<Void, Never>?
    private var canvasInspectionAttempts = 0
    private var canvasInspectionSummary = ""
    private var loginWindow: NSWindow?
    private var visibleCaptureWindow: NSWindow?
    private var hasStartedVisibleCaptureRetry = false
    private var hasDetectedVerificationInterstitial = false
    private var isCaptureScriptInFlight = false
    private var xiaohongshuInspectionTask: Task<Void, Never>?
    private var xiaohongshuExpectedNoteID: String?
    private var hasReloadedXiaohongshuAfterLogin = false

    init(dataStore: WKWebsiteDataStore = .default()) {
        self.dataStore = dataStore
        super.init()
    }

    func capture(url: URL) async throws -> WebArticle {
        guard url.scheme?.lowercased() == "https", url.host?.isEmpty == false else {
            throw WebCaptureSessionError.invalidURL
        }
        guard activeWebView == nil else { throw WebCaptureSessionError.alreadyCapturing }
        return try await withCheckedThrowingContinuation { continuation in
            captureContinuation = continuation
            originalCaptureURL = url
            xiaohongshuExpectedNoteID = XiaohongshuNoteLink.noteID(in: url)
            hasReloadedXiaohongshuAfterLogin = false
            staticDocumentFailureStage = nil
            hasStartedVisibleCaptureRetry = false
            hasDetectedVerificationInterstitial = false
            canvasInspectionAttempts = 0
            canvasInspectionSummary = ""
            let candidates = IfengArticleURLResolver.captureCandidates(for: url)
            pendingCaptureURLs = Array(candidates.dropFirst())
            startCapture(url: candidates[0])
        }
    }

    /// Opens only a Nexus-owned visible WebKit window. This is intentionally not called while
    /// silently capturing a public article, and it does not inspect the resulting login state.
    func beginLogin(url: URL) {
        guard url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        let webView = WKWebView(
            frame: NSRect(x: 0, y: 0, width: 900, height: 680),
            configuration: configuration
        )
        webView.load(URLRequest(url: url))
        let window = NSWindow(
            contentRect: webView.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Nexus 网页登录"
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        loginWindow = window
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === activeWebView else { return }
        if let sourceURL = originalCaptureURL, XiaohongshuNoteLink.isNoteSource(sourceURL) {
            xiaohongshuInspectionTask?.cancel()
            xiaohongshuInspectionTask = Task { @MainActor [weak self, weak webView] in
                while !Task.isCancelled, let self, let webView,
                      webView === self.activeWebView {
                    if await self.inspectXiaohongshuNote(in: webView, sourceURL: sourceURL) { return }
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
            return
        }
        inspectLoadedDocument(in: webView)
    }

    private func inspectXiaohongshuNote(in webView: WKWebView, sourceURL: URL) async -> Bool {
        guard !webView.isLoading, let address = webView.url else { return false }
        if XiaohongshuNoteLink.isLoginPage(address) {
            if xiaohongshuExpectedNoteID == nil {
                xiaohongshuExpectedNoteID = XiaohongshuNoteLink.loginDestinationNoteID(in: address)
            }
            if visibleCaptureWindow == nil {
                captureTimeoutWorkItem?.cancel()
                presentVisibleCaptureWindow(
                    containing: webView,
                    title: "Nexus 小红书收藏（登录后自动继续）",
                    activatesApplication: true
                )
                beginCaptureTimeout(for: webView, milliseconds: 180_000)
            }
            return false
        }
        guard let noteID = XiaohongshuNoteLink.noteID(in: address) else {
            // If login lands on the home page, revisit the exact share URL once.
            if visibleCaptureWindow != nil, !hasReloadedXiaohongshuAfterLogin,
               XiaohongshuNoteLink.isWebsite(address), ["/", "/explore"].contains(address.path) {
                hasReloadedXiaohongshuAfterLogin = true
                loadURLRequest(for: sourceURL, in: webView)
                return false
            }
            finishCapture(.failure(WebCaptureSessionError.invalidArticle("未打开小红书笔记详情")))
            return true
        }
        if let expectedID = xiaohongshuExpectedNoteID, noteID != expectedID {
            finishCapture(.failure(WebCaptureSessionError.invalidArticle("小红书笔记与原链接不一致")))
            return true
        }
        xiaohongshuExpectedNoteID = noteID
        let payload = try? await webView.callAsyncJavaScript(
            XiaohongshuNoteCapture.javaScript, arguments: ["noteID": noteID], in: nil, contentWorld: .page
        )
        guard !Task.isCancelled, webView === activeWebView else { return true }
        guard webView.url == address,
              let article = XiaohongshuNoteCapture.article(from: payload, noteURL: address, sourceURL: sourceURL) else {
            return false
        }
        finishCapture(.success(article))
        return true
    }

    private func inspectLoadedDocument(in webView: WKWebView) {
        webView.callAsyncJavaScript(
            WebCaptureVerificationPagePolicy.javaScriptInspectionBody,
            arguments: [:],
            in: nil,
            in: .page
        ) { [weak self] result in
            guard let self, webView === self.activeWebView else { return }
            guard case let .success(value) = result else {
                // A navigation can invalidate this inspection while the WAF redirects. The
                // bounded attempt timeout below will handle a page that never completes.
                return
            }
            guard (value as? Bool) != true else {
                self.presentVerificationWindowIfNeeded(in: webView)
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self, weak webView] in
                    guard let self, let webView, webView === self.activeWebView else { return }
                    self.inspectLoadedDocument(in: webView)
                }
                return
            }
            self.inspectCanvasReader(in: webView)
        }
    }

    private func inspectCanvasReader(in webView: WKWebView) {
        webView.callAsyncJavaScript(
            CanvasReportCaptureSession.inspectionScript,
            arguments: [:],
            in: nil,
            in: .page
        ) { [weak self] result in
            guard let self, webView === self.activeWebView else { return }
            guard case let .success(value) = result else {
                self.captureArticle(from: webView)
                return
            }
            let inspection = CanvasReportCaptureSession.inspection(from: value)
            if let descriptor = inspection.descriptor {
                self.canvasInspectionSummary = "reader pages=\(descriptor.pageCount), canvases=\(descriptor.initiallyRenderedCanvasPageCount), scrollable=\(descriptor.hasScrollableViewer), title=\(inspection.title), body=\(inspection.bodyPreview)"
            } else {
                self.canvasInspectionSummary = "reader structure missing, title=\(inspection.title), body=\(inspection.bodyPreview)"
            }
            if let descriptor = inspection.descriptor,
               CanvasReportCapturePolicy.isEligible(descriptor) {
                self.captureCanvasReader(
                    descriptor: descriptor,
                    title: inspection.title,
                    from: webView
                )
                return
            }
            if let descriptor = inspection.descriptor,
               descriptor.pageCount > 0,
               descriptor.pageCount <= CanvasReportCapturePolicy.maximumPageCount,
               descriptor.hasScrollableViewer,
               self.canvasInspectionAttempts < 20 {
                let session = self.canvasCaptureSession ?? CanvasReportCaptureSession()
                self.canvasCaptureSession = session
                session.prepareReaderForRender(in: webView, pageCount: descriptor.pageCount)
                self.canvasInspectionAttempts += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self, weak webView] in
                    guard let self, let webView, webView === self.activeWebView else { return }
                    self.inspectCanvasReader(in: webView)
                }
                return
            }
            if let sourceURL = self.originalCaptureURL,
               CanvasReportCapturePolicy.requiresLayoutHostBeforeLoading(sourceURL),
               self.canvasInspectionAttempts < 160 {
                // This reader is a client-rendered application: didFinish means only that the
                // application shell arrived, not that its PDF pages exist yet.
                self.canvasInspectionAttempts += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self, weak webView] in
                    guard let self, let webView, webView === self.activeWebView else { return }
                    self.inspectCanvasReader(in: webView)
                }
                return
            }
            self.captureArticle(from: webView)
        }
    }

    private func captureCanvasReader(
        descriptor: CanvasReportDescriptor,
        title: String,
        from webView: WKWebView
    ) {
        guard canvasCaptureTask == nil,
              let sourceURL = originalCaptureURL else { return }
        captureTimeoutWorkItem?.cancel()
        let session = canvasCaptureSession ?? CanvasReportCaptureSession()
        canvasCaptureSession = session
        beginCaptureTimeout(for: webView, milliseconds: 600_000)
        let metadata = WebArticleMetadata(
            title: title.isEmpty ? (webView.title ?? sourceURL.host ?? "网页报告") : title,
            sourceURL: sourceURL
        )
        canvasCaptureTask = Task { [weak self, weak webView] in
            guard let self, let webView else { return }
            do {
                let article = try await session.capture(in: webView, descriptor: descriptor, metadata: metadata)
                guard !Task.isCancelled, webView === self.activeWebView else { return }
                self.canvasCaptureTask = nil
                self.canvasCaptureSession = nil
                self.retryOrFinish(.success(article))
            } catch {
                guard webView === self.activeWebView else { return }
                self.canvasCaptureTask = nil
                self.canvasCaptureSession = nil
                self.retryOrFinish(.failure(error))
            }
        }
    }

    private func captureArticle(from webView: WKWebView) {
        guard !isCaptureScriptInFlight else { return }
        isCaptureScriptInFlight = true
        webView.callAsyncJavaScript(
            Self.captureScript,
            arguments: [:],
            in: nil,
            in: .page
        ) { [weak self] result in
            guard let self, webView === self.activeWebView else { return }
            self.isCaptureScriptInFlight = false
            switch result {
            case let .success(value):
                if ProcessInfo.processInfo.environment["NEXUS_CAPTURE_MEDIA_DIAGNOSTICS"] == "1",
                   let media = Self.mediaDiagnostics(from: value) {
                    print(
                        "web-capture-media documentImages=\(media.documentImages) shareMediaContainers=\(media.shareMediaContainers) shareMediaImages=\(media.shareMediaImages) declaredPictureImages=\(media.declaredPictureImages) resolvedPictureImages=\(media.resolvedPictureImages)"
                    )
                }
                let article = Self.article(
                    from: value,
                    fallbackURL: webView.url,
                    sourceURLOverride: self.originalCaptureURL
                )
                if case .failure = article, Self.shouldRetryRenderedContent(from: value) {
                    self.retryDocumentInspection(in: webView)
                    return
                }
                if case .failure = article {
                    let details = self.canvasInspectionSummary.isEmpty
                        ? "网页正文结构未通过校验"
                        : self.canvasInspectionSummary
                    self.retryOrFinish(.failure(WebCaptureSessionError.invalidArticle(details)))
                } else {
                    self.retryOrFinish(article)
                }
            case let .failure(error):
                let nsError = error as NSError
                let exceptionMessage = nsError.userInfo["WKJavaScriptExceptionMessage"] as? String
                    ?? nsError.localizedDescription
                if WebCaptureNavigationRecoveryPolicy.shouldAwaitNextDocument(
                    errorDomain: nsError.domain,
                    errorCode: nsError.code,
                    exceptionMessage: exceptionMessage
                ) {
                    self.retryDocumentInspection(in: webView)
                    return
                }
                self.retryOrFinish(.failure(WebCaptureSessionError.invalidArticle("网页正文脚本执行失败")))
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        guard webView === activeWebView else { return }
        retryOrFinish(.failure(Self.navigationFailure(error)))
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        guard webView === activeWebView else { return }
        retryOrFinish(.failure(Self.navigationFailure(error)))
    }

    private func startCapture(url: URL) {
        activeWebView?.navigationDelegate = nil
        captureTimeoutWorkItem?.cancel()
        staticDocumentTask?.cancel()
        canvasCaptureTask?.cancel()
        canvasCaptureTask = nil
        canvasCaptureSession?.cancel()
        canvasCaptureSession = nil
        isCaptureScriptInFlight = false
        canvasInspectionAttempts = 0
        canvasInspectionSummary = ""
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        let webView = WKWebView(
            frame: NSRect(
                x: 0,
                y: 0,
                width: WebCaptureRenderViewport.width,
                height: WebCaptureRenderViewport.height
            ),
            configuration: configuration
        )
        webView.customUserAgent = WebCaptureUserAgentPolicy.customUserAgent(for: url)
        webView.navigationDelegate = self
        activeWebView = webView

        if WebCaptureUserAgentPolicy.requiresVisibleRenderHostBeforeLoading(for: url) {
            presentVisibleCaptureWindow(
                containing: webView,
                title: "Nexus 正在采集公众号图文",
                activatesApplication: false
            )
        }

        if WebCaptureUserAgentPolicy.shouldFetchStaticDocument(for: url) {
            staticDocumentTask = Task { [weak self, weak webView] in
                let document = await Self.fetchStaticDocument(from: url)
                guard !Task.isCancelled,
                      let self,
                      let webView,
                      webView === self.activeWebView else { return }

                self.staticDocumentFailureStage = document == nil
                    ? .staticDocumentUnavailable
                    : .staticDocumentRejected
                self.beginCaptureTimeout(for: webView)
                if let document {
                    webView.loadHTMLString(
                        WebCaptureStaticDocumentPolicy.scriptFreeDocument(from: document),
                        baseURL: url
                    )
                } else {
                    self.loadURLRequest(for: url, in: webView)
                }
            }
            return
        }

        let requiresCanvasReaderHost = CanvasReportCapturePolicy.requiresLayoutHostBeforeLoading(url)
        if requiresCanvasReaderHost {
            let session = CanvasReportCaptureSession()
            canvasCaptureSession = session
            session.preparePotentialReaderForLoad(in: webView)
        }
        if requiresCanvasReaderHost {
            beginCaptureTimeout(for: webView, milliseconds: 90_000)
        } else {
            beginCaptureTimeout(for: webView)
        }
        loadURLRequest(for: url, in: webView)
    }

    private func beginCaptureTimeout(for webView: WKWebView) {
        beginCaptureTimeout(
            for: webView,
            milliseconds: WebContentRootSelector.verificationNavigationMaximumWaitMilliseconds
        )
    }

    private func beginCaptureTimeout(for webView: WKWebView, milliseconds: Int) {
        let timeout = DispatchWorkItem { [weak self, weak webView] in
            guard let self, let webView, webView === self.activeWebView else { return }
            let error: WebCaptureSessionError
            if let sourceURL = self.originalCaptureURL, XiaohongshuNoteLink.isNoteSource(sourceURL),
               let address = webView.url, XiaohongshuNoteLink.isLoginPage(address) {
                error = .xiaohongshuLoginRequired
            } else {
                error = .loadFailed("网页加载超时")
            }
            self.retryOrFinish(.failure(error))
        }
        captureTimeoutWorkItem = timeout
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(milliseconds),
            execute: timeout
        )
    }

    private func loadURLRequest(for url: URL, in webView: WKWebView) {
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    private static func fetchStaticDocument(from url: URL) async -> String? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue(WebCaptureUserAgentPolicy.customUserAgent(for: url), forHTTPHeaderField: "User-Agent")
        request.setValue(
            "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            forHTTPHeaderField: "Accept"
        )
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  let html = String(data: data, encoding: .utf8),
                  WebCaptureStaticDocumentPolicy.accepts(
                    statusCode: httpResponse.statusCode,
                    html: html
                  ) else {
                return nil
            }
            return html
        } catch {
            return nil
        }
    }

    private func retryOrFinish(_ result: Result<WebArticle, Error>) {
        if case .failure = result,
           let retryURL = pendingCaptureURLs.first {
            pendingCaptureURLs.removeFirst()
            startCapture(url: retryURL)
            return
        }

        if case .failure = result, beginCaptureRetryIfNeeded() {
            return
        }

        finishCapture(terminalCaptureResult(from: result))
    }

    private func presentVerificationWindowIfNeeded(in webView: WKWebView) {
        guard !hasDetectedVerificationInterstitial,
              let sourceURL = originalCaptureURL,
              WebCaptureUserAgentPolicy.shouldPresentVisibleFallback(for: sourceURL) else { return }

        hasDetectedVerificationInterstitial = true
        hasStartedVisibleCaptureRetry = true
        captureTimeoutWorkItem?.cancel()
        presentVisibleCaptureWindow(
            containing: webView,
            title: "Nexus 公众号采集（请完成微信验证）",
            activatesApplication: true
        )
        beginCaptureTimeout(for: webView, milliseconds: 120_000)
    }

    private func beginCaptureRetryIfNeeded() -> Bool {
        guard !hasStartedVisibleCaptureRetry,
              let sourceURL = originalCaptureURL,
              WebCaptureUserAgentPolicy.shouldPresentVisibleFallback(for: sourceURL),
              let webView = activeWebView else {
            return false
        }

        hasStartedVisibleCaptureRetry = true
        captureTimeoutWorkItem?.cancel()
        captureTimeoutWorkItem = nil
        isCaptureScriptInFlight = false

        presentVisibleCaptureWindow(
            containing: webView,
            title: "Nexus 正在后台重试公众号采集",
            activatesApplication: false
        )

        beginCaptureTimeout(for: webView, milliseconds: 120_000)
        loadURLRequest(for: sourceURL, in: webView)
        return true
    }

    private func presentVisibleCaptureWindow(
        containing webView: WKWebView,
        title: String,
        activatesApplication: Bool
    ) {
        let contentRect = NSRect(x: 0, y: 0, width: 920, height: 700)
        webView.frame = contentRect
        let window = visibleCaptureWindow ?? NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.delegate = self
        visibleCaptureWindow = window
        if activatesApplication {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            window.orderBack(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === visibleCaptureWindow else { return }
        visibleCaptureWindow = nil
        guard activeWebView != nil, captureContinuation != nil else { return }
        if let sourceURL = originalCaptureURL, XiaohongshuNoteLink.isNoteSource(sourceURL) {
            finishCapture(.failure(WebCaptureSessionError.xiaohongshuLoginRequired))
            return
        }
        retryOrFinish(.failure(WebCaptureSessionError.loadFailed("网页解析窗口被关闭")))
    }

    private func terminalCaptureResult(from result: Result<WebArticle, Error>) -> Result<WebArticle, Error> {
        guard case .failure = result,
              let staticDocumentFailureStage else {
            return result
        }
        return .failure(WebCaptureSessionError.captureFailed(staticDocumentFailureStage))
    }

    private static func navigationFailure(_ error: any Error) -> WebCaptureSessionError {
        let nsError = error as NSError
        return .loadFailed("\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)")
    }

    private func finishCapture(_ result: Result<WebArticle, Error>) {
        let continuation = captureContinuation
        captureContinuation = nil
        xiaohongshuInspectionTask?.cancel()
        xiaohongshuInspectionTask = nil
        visibleCaptureWindow?.delegate = nil
        visibleCaptureWindow?.close()
        visibleCaptureWindow = nil
        activeWebView?.navigationDelegate = nil
        activeWebView = nil
        isCaptureScriptInFlight = false
        originalCaptureURL = nil
        pendingCaptureURLs = []
        staticDocumentFailureStage = nil
        hasStartedVisibleCaptureRetry = false
        canvasInspectionSummary = ""
        captureTimeoutWorkItem?.cancel()
        captureTimeoutWorkItem = nil
        staticDocumentTask?.cancel()
        staticDocumentTask = nil
        canvasCaptureTask?.cancel()
        canvasCaptureTask = nil
        canvasCaptureSession?.cancel()
        canvasCaptureSession = nil
        continuation?.resume(with: result)
    }

    private func retryDocumentInspection(in webView: WKWebView) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self, weak webView] in
            guard let self, let webView, webView === self.activeWebView else { return }
            self.inspectLoadedDocument(in: webView)
        }
    }

    private static func article(
        from value: Any?,
        fallbackURL: URL?,
        sourceURLOverride: URL?
    ) -> Result<WebArticle, Error> {
        guard let payload = value as? [String: Any],
              let sourceText = payload["sourceURL"] as? String,
              let capturedSourceURL = URL(string: sourceText) ?? fallbackURL,
              let title = payload["title"] as? String,
              let rawNodes = payload["nodes"] as? [[String: Any]] else {
            return .failure(WebCaptureSessionError.invalidArticle("网页返回载荷不完整"))
        }
        let sourceURL = sourceURLOverride ?? capturedSourceURL
        let publicationCandidates = payload["publicationCandidates"] as? [String] ?? []
        let publishedAt = publicationCandidates.lazy
            .compactMap { WebPublicationDate.normalized($0, sourceURL: capturedSourceURL) }
            .first
        let metadata = WebArticleMetadata(
            title: title,
            sourceURL: sourceURL,
            siteName: payload["siteName"] as? String,
            author: payload["author"] as? String,
            publishedAt: publishedAt,
            summary: payload["summary"] as? String,
            iconURL: (payload["iconURL"] as? String).flatMap(URL.init(string:)),
            coverURL: (payload["coverURL"] as? String).flatMap(URL.init(string:))
        )
        let nodes = rawNodes.compactMap(node(from:))
        guard let rawDiagnostics = payload["diagnostics"] as? [String: Any],
              let rawRootKind = rawDiagnostics["rootKind"] as? String,
              let rootKind = WebContentRootKind(rawValue: rawRootKind),
              let retainedTextCharacters = rawDiagnostics["retainedTextCharacters"] as? Int,
              let retainedBlockCount = rawDiagnostics["retainedBlockCount"] as? Int,
              let droppedNoiseBlockCount = rawDiagnostics["droppedNoiseBlockCount"] as? Int,
              let endedAtContentBoundary = rawDiagnostics["endedAtContentBoundary"] as? Bool,
              let containsTerminalNoise = rawDiagnostics["containsTerminalNoise"] as? Bool,
              let rootScore = rawDiagnostics["rootScore"] as? Int,
              let linkTextRatio = rawDiagnostics["linkTextRatio"] as? Double,
              let completedCandidateScan = rawDiagnostics["completedCandidateScan"] as? Bool else {
            return .failure(WebCaptureSessionError.invalidArticle("网页正文诊断信息不完整"))
        }
        let diagnostics = WebContentCaptureDiagnostics(
            rootKind: rootKind,
            retainedTextCharacters: retainedTextCharacters,
            retainedBlockCount: retainedBlockCount,
            droppedNoiseBlockCount: droppedNoiseBlockCount,
            endedAtContentBoundary: endedAtContentBoundary,
            containsTerminalNoise: containsTerminalNoise,
            rootScore: rootScore,
            linkTextRatio: linkTextRatio,
            completedCandidateScan: completedCandidateScan,
            declaredPictureImageCount: rawDiagnostics["declaredPictureImageCount"] as? Int ?? 0,
            resolvedPictureImageCount: rawDiagnostics["resolvedPictureImageCount"] as? Int ?? 0
        )
        guard let article = WebArticle.validated(metadata: metadata, nodes: nodes),
              WebContentCapturePolicy.verdict(
                metadata: article.metadata,
                nodes: article.nodes,
                diagnostics: diagnostics
              ) == .fullArticle else {
            return .failure(WebCaptureSessionError.invalidArticle("网页正文未通过内容校验"))
        }
        return .success(article)
    }

    private static func shouldRetryRenderedContent(from value: Any?) -> Bool {
        guard let payload = value as? [String: Any],
              let rawDiagnostics = payload["diagnostics"] as? [String: Any],
              let rawRootKind = rawDiagnostics["rootKind"] as? String,
              let rootKind = WebContentRootKind(rawValue: rawRootKind),
              let retainedTextCharacters = rawDiagnostics["retainedTextCharacters"] as? Int else {
            return false
        }
        return WebContentCapturePolicy.shouldRetryCapture(
            rootKind: rootKind,
            retainedTextCharacters: retainedTextCharacters
        )
    }

    private static func mediaDiagnostics(from value: Any?) -> (
        documentImages: Int,
        shareMediaContainers: Int,
        shareMediaImages: Int,
        declaredPictureImages: Int,
        resolvedPictureImages: Int
    )? {
        guard let payload = value as? [String: Any],
              let diagnostics = payload["diagnostics"] as? [String: Any],
              let documentImages = diagnostics["documentImageCount"] as? Int,
              let shareMediaContainers = diagnostics["shareMediaContainerCount"] as? Int,
              let shareMediaImages = diagnostics["shareMediaImageCount"] as? Int else {
            return nil
        }
        return (
            documentImages,
            shareMediaContainers,
            shareMediaImages,
            diagnostics["declaredPictureImageCount"] as? Int ?? 0,
            diagnostics["resolvedPictureImageCount"] as? Int ?? 0
        )
    }

    private static func hasCanvasReaderStructure(_ value: Any?) -> Bool {
        guard let payload = value as? [String: Any],
              let pageCount = payload["pageCount"] as? Int else { return false }
        return pageCount > 0 && pageCount <= CanvasReportCapturePolicy.maximumPageCount
    }

    private static func node(from value: [String: Any]) -> WebArticleNode? {
        let textRuns = (value["runs"] as? [[String: Any]])?.compactMap { run -> WebArticleTextRun? in
            guard let text = run["text"] as? String else { return nil }
            let linkURL = (run["linkURL"] as? String).flatMap(URL.init(string:))
            return .init(text: text, linkURL: linkURL)
        }
        let hasInlineLink = textRuns?.contains { $0.linkURL != nil } == true
        guard let type = value["type"] as? String else { return nil }
        switch type {
        case "heading":
            if hasInlineLink, let textRuns {
                return .richText(kind: .heading(level: value["level"] as? Int ?? 2), runs: textRuns)
            }
            return .heading(level: value["level"] as? Int ?? 2, text: value["text"] as? String ?? "")
        case "paragraph":
            if hasInlineLink, let textRuns { return .richText(kind: .paragraph, runs: textRuns) }
            return .paragraph(value["text"] as? String ?? "")
        case "listItem":
            if hasInlineLink, let textRuns { return .richText(kind: .listItem, runs: textRuns) }
            return .listItem(value["text"] as? String ?? "")
        case "quote":
            if hasInlineLink, let textRuns { return .richText(kind: .quote, runs: textRuns) }
            return .quote(value["text"] as? String ?? "")
        case "code":
            return .code(language: value["language"] as? String, text: value["text"] as? String ?? "")
        case "image":
            guard let source = value["sourceURL"] as? String, let url = URL(string: source) else { return nil }
            return .image(sourceURL: url, alt: value["alt"] as? String)
        case "video":
            guard let source = value["sourceURL"] as? String, let url = URL(string: source) else { return nil }
            return .video(sourceURL: url, title: value["title"] as? String)
        default:
            return nil
        }
    }

    private static let captureScript = """
    const text = value => (value || '').replace(/\\s+/g, ' ').trim();
    const codeText = value => (value || '')
      .replace(/\\r\\n?/g, '\\n')
      .replace(/[ \\t]+\\n/g, '\\n')
      .replace(/\\n{3,}/g, '\\n\\n')
      .trim();
    const focusedArticleSelectors = \(WebContentRootSelector.javaScriptFocusedArticleSelectorArray);
    const directArticleBodySelectors = \(WebContentRootSelector.javaScriptDirectArticleBodySelectorArray);
    const rootSelectors = \(WebContentRootSelector.javaScriptSelectorArray);
    const genericSelectors = \(WebContentRootSelector.javaScriptGenericCandidateSelectorArray);
    const structuralNoiseTokens = \(WebContentCapturePolicy.javaScriptStructuralNoiseTokenArray);
    const terminalMarkerTexts = \(WebContentCapturePolicy.javaScriptTerminalMarkerTextArray);
    const terminalHeadingTexts = \(WebContentCapturePolicy.javaScriptTerminalHeadingTextArray);
    const imageLazyLoadAttributeNames = \(WebImageSourceSelector.javaScriptLazyLoadAttributeArray);
    const cssBackgroundImageURLPattern = \(WebImageSourceSelector.javaScriptBackgroundImageURLRegularExpression);
    const weChatShareMediaImageSelector = "\(WeChatPicturePageCapturePolicy.shareMediaImageSelector)";
    const weChatShareMediaFallbackImageSelector = "\(WeChatPicturePageCapturePolicy.shareMediaFallbackImageSelector)";
    const weChatShareMediaContainerSelector = '#page_top_area .share_media_swiper';
    const weChatPicturePageManifest = \(WeChatPicturePageCapturePolicy.picturePageManifestJavaScriptExpression);
    const weChatPicturePageManifestURLKey = "\(WeChatPicturePageCapturePolicy.picturePageManifestURLKey)";
    const isWeChatPictureHost = /^(?:www\\.)?mp\\.weixin\\.qq\\.com$/i.test(location.hostname);
    // Picture pages publish a full page-specific manifest, while their swiper may only mount a
    // small moving window of image elements. Count the declaration first; never infer it from
    // the visible DOM.
    const declaredPictureImageCount = isWeChatPictureHost && Array.isArray(weChatPicturePageManifest)
      ? weChatPicturePageManifest.length
      : 0;
    const meaningfulSelector = 'h1,h2,h3,p,li,blockquote,pre,img,video,iframe';
    const waitForRenderedDOM = () => new Promise(resolve => {
      const polling = \(WebContentRootSelector.stableDOMPollingMilliseconds);
      const maximumWait = \(WebContentRootSelector.stableDOMMaximumWaitMilliseconds);
      const startedAt = Date.now();
      const check = () => {
        const now = Date.now();
        if (now - startedAt >= maximumWait) {
          resolve();
          return;
        }
        setTimeout(check, polling);
      };
      setTimeout(check, polling);
    });

    await waitForRenderedDOM();

    const meta = names => {
      for (const name of names) {
        const element = document.querySelector('meta[name="' + name + '"], meta[property="' + name + '"]');
        const value = element && element.getAttribute('content');
        if (value) return text(value);
      }
      return '';
    };
    const hasStructuralNoiseToken = value => structuralNoiseTokens.some(token =>
      new RegExp('(^|[-_\\s])' + token.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\\\$&') + '($|[-_\\s])', 'i').test(value)
    );
    const isFocusedArticleRoot = element =>
      focusedArticleSelectors.some(selector => element.matches(selector));
    const isDirectArticleBodyRoot = element =>
      directArticleBodySelectors.some(selector => element.matches(selector));
    const rootKindFor = element => {
      if (isFocusedArticleRoot(element)) return 'siteSpecific';
      if (isDirectArticleBodyRoot(element)) return 'semanticArticle';
      if (element.matches('[itemprop="articleBody"],article,main,[role="main"]')) return 'semanticArticle';
      return 'genericCandidate';
    };
    const candidateInfo = (element, selector, semanticPriority, rootKind = rootKindFor(element)) => {
      const readableText = text(element.innerText || element.textContent);
      const classAndID = [element.id || '', typeof element.className === 'string' ? element.className : ''].join(' ');
      const linkTextCharacterCount = Array.from(element.querySelectorAll('a')).reduce(
        (total, link) => total + text(link.innerText || link.textContent).length,
        0
      );
      const metadataSignalCount = [
        element.querySelector('h1'),
        element.querySelector('time,[itemprop="datePublished"]'),
        element.querySelector('[rel="author"],[itemprop="author"],[class*="author"]')
      ].filter(Boolean).length;
      return {
        element,
        selector,
        readableCharacterCount: readableText.length,
        meaningfulBlockCount: element.querySelectorAll(meaningfulSelector).length,
        semanticPriority,
        rootKind,
        linkTextCharacterCount,
        metadataSignalCount,
        linkTextRatio: readableText.length > 0 ? Math.min(1, linkTextCharacterCount / readableText.length) : 1,
        isStructuralNoise: hasStructuralNoiseToken(classAndID)
      };
    };
    const candidateScore = candidate => {
      const textScore = Math.min(Math.max(candidate.readableCharacterCount, 0), \(WebContentRootSelector.maximumTextScore));
      const blockScore = Math.min(
        Math.max(candidate.meaningfulBlockCount, 0) * \(WebContentRootSelector.blockScore),
        \(WebContentRootSelector.maximumBlockScore)
      );
      const semanticScore = Math.max(candidate.semanticPriority, 0) * \(WebContentRootSelector.semanticPriorityScore);
      const metadataScore = Math.max(candidate.metadataSignalCount, 0) * \(WebContentRootSelector.metadataSignalScore);
      const linkPenalty = Math.round(candidate.linkTextRatio * \(WebContentRootSelector.linkTextRatioPenalty));
      return textScore + blockScore + semanticScore + metadataScore + linkPenalty * -1 - (candidate.isStructuralNoise ? \(WebContentRootSelector.noisePenalty) : 0);
    };
    const chooseRoot = () => {
      const candidates = [];
      const seenElements = new Set();
      const workDeadline = performance.now() + \(WebContentRootSelector.captureWorkMaximumMilliseconds);
      const candidateDeadline = Math.min(
        workDeadline,
        performance.now() + \(WebContentRootSelector.candidateEvaluationMaximumMilliseconds)
      );
      let genericCandidateCount = 0;
      let candidateScanTimedOut = false;
      const selectors = Array.from(new Set([...rootSelectors, ...genericSelectors]));
      genericScan: for (const selector of selectors) {
        const elements = document.querySelectorAll(selector);
        for (const element of elements) {
          if (
            genericCandidateCount >= \(WebContentRootSelector.maximumGenericCandidates) ||
            performance.now() >= candidateDeadline
          ) {
            candidateScanTimedOut = true;
            break genericScan;
          }
          if (seenElements.has(element)) continue;
          seenElements.add(element);
          const semanticPriority = isFocusedArticleRoot(element) ? 4
            : isDirectArticleBodyRoot(element) ? 4
            : element.matches('[itemprop="articleBody"]') ? 4
            : element.matches('article,main,[role="main"]') ? 3
            : element.matches('[class*="article"],[class*="post"],[class*="entry"],[id*="article"],[id*="content"],[class*="content"]') ? 1
            : 0;
          candidates.push(candidateInfo(element, selector, semanticPriority));
          genericCandidateCount += 1;
        }
      }
      const eligible = candidates.filter(candidate =>
        candidate.readableCharacterCount >= \(WebContentRootSelector.minimumReadableCharacters)
      );
      eligible.sort((left, right) => candidateScore(right) - candidateScore(left));
      const best = eligible[0];
      return {
        root: best?.element || document.querySelector('\(WebContentRootSelector.bodyFallbackSelector)'),
        rootKind: best?.rootKind || 'bodyFallback',
        rootScore: best ? candidateScore(best) : 0,
        linkTextRatio: best?.linkTextRatio ?? 1,
        completedCandidateScan: Boolean(best) && (!candidateScanTimedOut || best.semanticPriority > 0),
        workDeadline
      };
    };
    const {root, rootKind, rootScore, linkTextRatio, completedCandidateScan, workDeadline} = chooseRoot();
    if (!root) return {
      sourceURL: location.href,
      title: text(document.title),
      nodes: [],
      diagnostics: {
        rootKind: 'bodyFallback', retainedTextCharacters: 0, retainedBlockCount: 0,
        droppedNoiseBlockCount: 0, endedAtContentBoundary: false, containsTerminalNoise: false,
        rootScore: 0, linkTextRatio: 1, completedCandidateScan: false,
        documentImageCount: document.images.length,
        shareMediaContainerCount: document.querySelectorAll(weChatShareMediaContainerSelector).length,
        shareMediaImageCount: document.querySelectorAll(weChatShareMediaImageSelector).length,
        declaredPictureImageCount,
        resolvedPictureImageCount: 0
      }
    };
    const iconURL = (() => {
      const links = Array.from(document.querySelectorAll("link[rel~='icon'], link[rel='shortcut icon'], link[rel='apple-touch-icon']"));
      for (const link of links) {
        const href = link.getAttribute('href') || '';
        try {
          const url = new URL(href, document.baseURI);
          if (url.protocol === 'https:') return url.href;
        } catch (_) {}
      }
      try {
        const fallback = new URL('/favicon.ico', location.origin);
        return fallback.protocol === 'https:' ? fallback.href : '';
      } catch (_) {
        return '';
      }
    })();
    const nodes = [];
    const videoURLs = new Set();
    const publicHTTPSURL = candidates => {
      for (const candidate of candidates) {
        if (!candidate) continue;
        const sourceCandidates = String(candidate).trim().split(\(WebImageSourceSelector.javaScriptSourceSetSeparator)).map(entry =>
          entry.trim().split(/\\s+/)[0]
        );
        for (const source of sourceCandidates) {
          if (!source) continue;
          try {
            const normalized = source.startsWith('//') ? 'https:' + source : source;
            if (!/^https:\\/\\//i.test(normalized)) continue;
            const url = new URL(normalized);
            if (url.protocol === 'https:') return url.href;
          } catch (_) {}
        }
      }
      return '';
    };
    const coverURL = publicHTTPSURL([
      meta(['og:image:secure_url', 'og:image', 'twitter:image'])
    ]);
    const sohuArticleImages = (() => {
      if (!/(^|\\.)sohu\\.com$/i.test(location.hostname)) return [];
      const manifest = globalThis.cfgs?.imgsList;
      if (!Array.isArray(manifest)) return [];
      return manifest
        .map(image => typeof image?.url === 'string' ? image.url : '')
        .filter(url => /^https:\\/\\//i.test(url));
    })();
    const declaredImageSources = element => {
      const namedSources = imageLazyLoadAttributeNames.map(name => element.getAttribute(name));
      const compatibleDataSources = Array.from(element.attributes || [])
        .filter(attribute => attribute.name.startsWith('data-'))
        .filter(attribute => /(?:src|url|image|original|lazy|actual|crop)/i.test(attribute.name))
        .map(attribute => attribute.value);
      return [...namedSources, ...compatibleDataSources];
    };
    const imageSourceCandidates = element => {
      const picture = element.closest && element.closest('picture');
      const pictureSources = picture ? Array.from(picture.querySelectorAll('source')) : [];
      const pictureDeclaredSources = pictureSources.flatMap(source => declaredImageSources(source));
      const pictureEagerSources = pictureSources.flatMap(source => [
        source.currentSrc,
        source.getAttribute('src'),
        source.getAttribute('srcset')
      ]);
      return [
        // Lazy attributes identify the source the publisher intended for this exact image.
        // In an offscreen WebKit view, currentSrc can otherwise be a stale virtualized image.
        ...declaredImageSources(element),
        ...pictureDeclaredSources,
        element.currentSrc,
        element.getAttribute('src'),
        element.getAttribute('srcset'),
        ...pictureEagerSources
      ];
    };
    const retainedImageURLs = new Set();
    const addImageSource = (source, alt, {allowDuplicate = false} = {}) => {
      try {
        const url = new URL(source);
        if (url.protocol !== 'https:' || (!allowDuplicate && retainedImageURLs.has(url.href))) return false;
        retainedImageURLs.add(url.href);
        nodes.push({type: 'image', sourceURL: url.href, alt: text(alt)});
        return true;
      } catch (_) {
        return false;
      }
    };
    const numericAttribute = (element, names) => {
      for (const name of names) {
        const value = Number(element.getAttribute(name));
        if (Number.isFinite(value) && value > 0) return value;
      }
      return 0;
    };
    const isTrackingPixel = element => {
      const width = numericAttribute(element, ['data-w', 'width']) || Number(element.naturalWidth) || 0;
      const height = numericAttribute(element, ['data-h', 'height']) || Number(element.naturalHeight) || 0;
      return width > 0 && height > 0 && width <= 1 && height <= 1;
    };
    const declaredImageSource = element => {
      const picture = element.closest && element.closest('picture');
      const pictureSources = picture ? Array.from(picture.querySelectorAll('source')) : [];
      return publicHTTPSURL([
        ...declaredImageSources(element),
        ...pictureSources.flatMap(source => declaredImageSources(source))
      ]);
    };
    const inlineBackgroundImageSources = element => {
      const values = [
        element.style?.backgroundImage || '',
        element.getAttribute('style') || '',
        element.getAttribute('data-background') || '',
        element.getAttribute('data-background-image') || '',
        element.getAttribute('data-bg') || ''
      ];
      return values.flatMap(value => {
        const matches = Array.from(String(value).matchAll(cssBackgroundImageURLPattern));
        return matches.map(match => match[1] || '');
      });
    };
    let sohuArticleImageIndex = 0;
    const addImage = element => {
      const declaredSource = declaredImageSource(element);
      const manifestSource = sohuArticleImages[sohuArticleImageIndex] || '';
      if (sohuArticleImages.length > 0) sohuArticleImageIndex += 1;
      if (isTrackingPixel(element) && !declaredSource && !manifestSource) return 0;
      const source = declaredSource || publicHTTPSURL(imageSourceCandidates(element)) || manifestSource;
      return addImageSource(source, element.alt) ? 1 : 0;
    };
    const addInlineBackgroundImages = element => {
      let added = 0;
      for (const source of inlineBackgroundImageSources(element)) {
        if (addImageSource(source, element.getAttribute('aria-label') || '')) added += 1;
      }
      return added;
    };
    const addWeChatShareMediaImages = () => {
      if (!isWeChatPictureHost) return {declared: 0, resolved: 0, fromManifest: false};
      if (declaredPictureImageCount > 0) {
        let resolved = 0;
        // The manifest order is the reader's slide order. Do not deduplicate it: a repeated
        // source is still a distinct slide and must keep its place in the saved document.
        for (const item of weChatPicturePageManifest) {
          const source = typeof item?.[weChatPicturePageManifestURLKey] === 'string'
            ? item[weChatPicturePageManifestURLKey]
            : '';
          if (addImageSource(source, '', {allowDuplicate: true})) resolved += 1;
        }
        return {
          declared: declaredPictureImageCount,
          resolved,
          fromManifest: declaredPictureImageCount >= \(WeChatPicturePageCapturePolicy.minimumPictureCount)
        };
      }
      const preferredImages = Array.from(document.querySelectorAll(weChatShareMediaImageSelector));
      const pageTopImages = Array.from(document.querySelectorAll(weChatShareMediaFallbackImageSelector));
      const supplementalDocumentImages = root.querySelectorAll('img').length <= 1
        ? Array.from(document.images).filter(image =>
            !root.contains(image) && !image.closest('nav,header,footer,[role="navigation"],[role="complementary"]')
          )
        : [];
      const images = preferredImages.length > 0
        ? preferredImages
        : pageTopImages.length > 0
          ? pageTopImages
          : supplementalDocumentImages;
      let resolved = 0;
      for (const image of images) {
        resolved += addImage(image);
      }
      return {declared: 0, resolved, fromManifest: false};
    };
    const weChatPicturePageState = addWeChatShareMediaImages();
    const supplementalImageCount = weChatPicturePageState.resolved;
    const isVideoURL = url => {
      const host = url.hostname.toLowerCase();
      return /(^|\\.)(bilibili\\.com|youtube\\.com|youtu\\.be|vimeo\\.com|douyin\\.com|iesdouyin\\.com|kuaishou\\.com)$/.test(host) ||
        /\\.(mp4|m4v|mov|webm|m3u8)(?:$|[?#])/i.test(url.pathname + url.search);
    };
    const addVideo = element => {
      const nestedSource = element.querySelector && element.querySelector('source');
      const source = element.currentSrc || element.getAttribute('src') || element.getAttribute('data-src') || nestedSource?.getAttribute('src') || '';
      try {
        const url = new URL(source, document.baseURI);
        if (url.protocol !== 'https:' || videoURLs.has(url.href)) return;
        videoURLs.add(url.href);
        nodes.push({type: 'video', sourceURL: url.href, title: text(element.getAttribute('title') || element.getAttribute('aria-label') || '')});
      } catch (_) {}
    };
    const codeLanguage = element => {
      const code = element.querySelector('code');
      const classNames = [element.className, code?.className].filter(value => typeof value === 'string').join(' ');
      const match = classNames.match(/(?:^|\\s)(?:language|lang)-([a-z0-9+#._-]+)/i);
      return match?.[1] || '';
    };
    const inlineTextRuns = element => {
      const runs = [];
      const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
      let node;
      while ((node = walker.nextNode())) {
        const parent = node.parentElement;
        if (!parent || parent.closest('script,style,noscript,template')) continue;
        const value = String(node.nodeValue || '').replace(/\\s+/g, ' ');
        if (!value) continue;
        let linkURL = '';
        const anchor = parent.closest('a[href]');
        if (anchor) {
          try {
            const candidate = new URL(anchor.getAttribute('href') || '', document.baseURI);
            if (candidate.protocol === 'https:') linkURL = candidate.href;
          } catch (_) {}
        }
        const previous = runs[runs.length - 1];
        if (previous && previous.linkURL === linkURL) previous.text += value;
        else runs.push({text: value, linkURL});
      }
      if (runs.length === 0) return [];
      runs[0].text = runs[0].text.replace(/^\\s+/, '');
      runs[runs.length - 1].text = runs[runs.length - 1].text.replace(/\\s+$/, '');
      return runs.filter(run => run.text);
    };
    const isNestedStructuredBlock = element => element.parentElement?.closest('p,li,blockquote,pre') !== null;
    const clone = root.cloneNode(true);
    const report = (\(QuestMobileReportCapturePolicy.prepareBodyJavaScript))(root, clone);
    let droppedNoiseBlockCount = 0;
    const semanticNoiseSelector = 'nav,header,footer,aside,form,[role="navigation"],[role="complementary"]';
    const classDescriptor = element => {
      const values = [element.id || '', typeof element.className === 'string' ? element.className : ''];
      return values.join(' ').replace(/([a-z])([A-Z])/g, '$1 $2');
    };
    const directNoiseText = value => {
      const compact = text(value);
      if (compact.length > 120) return false;
      const actions = ['评论', '收藏', '分享', '手机看', '微信', 'QQ', '扫码', '下载', '打开'];
      return actions.filter(action => compact.includes(action)).length >= 2;
    };
    const isStructuralNoise = element => {
      if (element.matches('[aria-hidden="true"]') &&
          !(rootKind === 'siteSpecific' && \(WebContentCapturePolicy.preservesAriaHiddenMedia(rootKind: .siteSpecific)))) return true;
      if (element.matches(semanticNoiseSelector)) return true;
      const descriptor = classDescriptor(element);
      if (hasStructuralNoiseToken(descriptor)) return true;
      const controlCount = element.querySelectorAll('button,input,select,textarea').length;
      return controlCount > 0 && directNoiseText(element.innerText || element.textContent);
    };
    Array.from(clone.querySelectorAll('*')).forEach(element => {
      if (!isStructuralNoise(element)) return;
      droppedNoiseBlockCount += 1;
      element.remove();
    });
    const terminalBoundary = (element, content, started) => {
      if (!started) return false;
      const tag = element.tagName.toLowerCase();
      const terminalHeading = (tag === 'h2' || tag === 'h3') && content.length <= 16 &&
        terminalHeadingTexts.some(marker => content === marker || content.endsWith(marker));
      const matched = terminalMarkerTexts.some(marker => content === marker || content.startsWith(marker));
      if (!matched && !terminalHeading) return false;
      const structuralSignal = hasStructuralNoiseToken(classDescriptor(element.parentElement || element));
      return structuralSignal || terminalHeading || ((tag === 'h2' || tag === 'h3') && content.length <= 40);
    };
    let outputTimedOut = false;
    // A manifest-backed picture page may intentionally contain no prose blocks. Its declared
    // slides are already verified article media, so they establish the content boundary.
    let started = weChatPicturePageState.fromManifest && supplementalImageCount > 0;
    let endedAtContentBoundary = false;
    let retainedTextCharacters = 0;
    let retainedBlockCount = supplementalImageCount;
    // Some short-news templates put the entire body in a text node on the selected detail
    // container. `querySelectorAll` intentionally only walks semantic descendants, so preserve
    // that root-level text once without duplicating paragraphs nested below it.
    const directRootText = isDirectArticleBodyRoot(root)
      ? Array.from(clone.childNodes || [])
          .filter(node => node.nodeType === Node.TEXT_NODE)
          .map(node => text(node.textContent || ''))
          .filter(Boolean)
          .join(' ')
      : '';
    if (directRootText.length >= 20) {
      nodes.push({type: 'paragraph', text: directRootText});
      started = true;
      retainedTextCharacters += directRootText.length;
      retainedBlockCount += 1;
    }
    for (const element of clone.querySelectorAll('h1,h2,h3,p,li,blockquote,pre,img,video,iframe,a[href],[style*="background"],[data-background],[data-background-image],[data-bg]')) {
      if (performance.now() >= workDeadline) {
        outputTimedOut = true;
        break;
      }
      const tag = element.tagName.toLowerCase();
      if (tag === 'img') {
        // A manifest-backed picture page already added every slide above. Its virtualized image
        // elements are merely a viewport implementation detail, not more article media.
        if (weChatPicturePageState.fromManifest) continue;
        if (!started && rootKind !== 'siteSpecific') { droppedNoiseBlockCount += 1; continue; }
        if (!started) started = true;
        retainedBlockCount += addImage(element);
        continue;
      }
      if (weChatPicturePageState.fromManifest) {
        // Do not mix document background artwork into the manifest's exact slide sequence.
      } else if (!started && rootKind !== 'siteSpecific') {
        // Generic roots must begin with text; do not let a decorative page background turn
        // a navigation shell into an article capture.
      } else {
        const backgroundImageCount = addInlineBackgroundImages(element);
        if (backgroundImageCount > 0) {
          if (!started) started = true;
          retainedBlockCount += backgroundImageCount;
        }
      }
      if (tag === 'video' || tag === 'iframe') {
        if (!started) { droppedNoiseBlockCount += 1; continue; }
        addVideo(element);
        retainedBlockCount += 1;
        continue;
      }
      if (tag === 'a') {
        if (!started) { droppedNoiseBlockCount += 1; continue; }
        try {
          const url = new URL(element.getAttribute('href'), document.baseURI);
          if (url.protocol === 'https:' && isVideoURL(url) && !videoURLs.has(url.href)) {
            videoURLs.add(url.href);
            nodes.push({type: 'video', sourceURL: url.href, title: text(element.innerText || element.textContent)});
            retainedBlockCount += 1;
          }
        } catch (_) {}
        continue;
      }
      if (isNestedStructuredBlock(element) || (element.closest('pre') !== null && tag !== 'pre')) continue;
      const content = tag === 'pre' ? codeText(element.innerText || element.textContent) : text(element.innerText || element.textContent);
      if (!content) continue;
      if (terminalBoundary(element, content, started)) {
        endedAtContentBoundary = true;
        break;
      }
      if (!started) {
        if (tag === 'h1' || directNoiseText(content) || content.length < 20) {
          droppedNoiseBlockCount += 1;
          continue;
        }
        started = true;
      }
      const runs = tag === 'pre' ? [] : inlineTextRuns(element);
      if (tag === 'h1' || tag === 'h2' || tag === 'h3') nodes.push({type: 'heading', level: Number(tag[1]), text: content, runs});
      else if (tag === 'li') nodes.push({type: 'listItem', text: content, runs});
      else if (tag === 'blockquote') nodes.push({type: 'quote', text: content, runs});
      else if (tag === 'pre') nodes.push({type: 'code', language: codeLanguage(element), text: content});
      else nodes.push({type: 'paragraph', text: content, runs});
      retainedTextCharacters += content.length;
      retainedBlockCount += 1;
    }
    let sourceIsStandaloneVideo = (() => {
      try {
        const source = new URL(location.href);
        if (source.protocol !== 'https:' || !isVideoURL(source) || videoURLs.has(source.href)) return false;
        videoURLs.add(source.href);
        nodes.push({type: 'video', sourceURL: source.href, title: text(meta(['og:title', 'twitter:title']) || document.title)});
        return true;
      } catch (_) {
        return false;
      }
    })();
    // Some publishers keep their social image outside the selected article root. Preserve it as
    // both the Notion cover and the first media block, unless the body already contains it. A
    // manifest-backed WeChat gallery is the exception: its declared slide list is authoritative.
    if (coverURL && !weChatPicturePageState.fromManifest && !nodes.some(node =>
      node.type === 'image' && node.sourceURL === coverURL
    )) {
      nodes.unshift({type: 'image', sourceURL: coverURL, alt: ''});
      retainedBlockCount += 1;
    }
    if (outputTimedOut) return {
      sourceURL: location.href,
      title: text(document.title),
      nodes: [],
      diagnostics: {
        rootKind,
        retainedTextCharacters: 0,
        retainedBlockCount: 0,
        droppedNoiseBlockCount,
        endedAtContentBoundary: false,
        containsTerminalNoise: true,
        rootScore,
        linkTextRatio,
        completedCandidateScan: false,
        documentImageCount: document.images.length,
        shareMediaContainerCount: document.querySelectorAll(weChatShareMediaContainerSelector).length,
        shareMediaImageCount: document.querySelectorAll(weChatShareMediaImageSelector).length,
        declaredPictureImageCount: weChatPicturePageState.declared,
        resolvedPictureImageCount: weChatPicturePageState.resolved
      }
    };
    const confirmedContentBoundary = endedAtContentBoundary ||
      (started && rootKind !== 'bodyFallback' && completedCandidateScan) ||
      sourceIsStandaloneVideo;
    return {
      sourceURL: location.href,
      title: text(report?.title || meta(['og:title', 'twitter:title']) || document.title),
      siteName: meta(['og:site_name']),
      author: text(report?.author || meta(['author', 'article:author'])),
      publicationCandidates: (() => {
        const candidates = [report?.publishedAt, meta(['article:published_time'])];
        if (isWeChatPictureHost) {
          const publicationTime = document.querySelector('#publish_time, #js_publish_time');
          candidates.push(
            publicationTime?.getAttribute('datetime'), text(publicationTime?.textContent),
            window.ct, window.oriCreateTime
          );
        }
        candidates.push(meta(['date']), document.querySelector('time[itemprop="datePublished"]')?.getAttribute('datetime'));
        return candidates.filter(value => value != null).map(String).filter(Boolean);
      })(),
      summary: text(report?.summary || meta(['description', 'og:description'])),
      iconURL,
      coverURL,
      nodes,
      diagnostics: {
        rootKind,
        retainedTextCharacters,
        retainedBlockCount,
        droppedNoiseBlockCount,
        endedAtContentBoundary: confirmedContentBoundary,
        containsTerminalNoise: false,
        rootScore,
        linkTextRatio,
        completedCandidateScan,
        documentImageCount: document.images.length,
        shareMediaContainerCount: document.querySelectorAll(weChatShareMediaContainerSelector).length,
        shareMediaImageCount: document.querySelectorAll(weChatShareMediaImageSelector).length,
        declaredPictureImageCount: weChatPicturePageState.declared,
        resolvedPictureImageCount: weChatPicturePageState.resolved
      }
    };
    """
}
