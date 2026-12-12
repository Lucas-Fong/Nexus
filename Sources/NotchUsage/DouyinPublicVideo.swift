import Foundation
import NotchUsageCore
import WebKit

enum DouyinPublicVideoError: LocalizedError {
    case unavailable
    case downloadFailed

    var errorDescription: String? {
        switch self {
        case .unavailable: "这个分享链接没有提供可读取的公开视频。可以导入你已有的 MP4 或 MOV。"
        case .downloadFailed: "公开视频读取中断。可以重试，或导入你已有的 MP4 或 MOV。"
        }
    }
}

@MainActor
enum DouyinPublicVideo {
    private struct Playback {
        let url: URL
        let title: String?
        let pageURL: URL
    }

    static func prepare(
        shareURL: URL,
        onStage: @Sendable (String) async -> Void
    ) async throws -> DouyinVideoNote {
        await onStage("正在打开抖音公开视频")
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.timeoutIntervalForRequest = 15
        sessionConfiguration.timeoutIntervalForResource = 180
        sessionConfiguration.httpShouldSetCookies = false
        let session = URLSession(configuration: sessionConfiguration)
        defer { session.finishTasksAndInvalidate() }

        let watchURL = try await resolve(shareURL, using: session)
        var player = URLComponents(string: "https://open.douyin.com/player/video")!
        player.queryItems = [.init(name: "vid", value: watchURL.lastPathComponent), .init(name: "autoplay", value: "0")]
        let playback = try await findPlayback(playerURL: player.url!, watchURL: watchURL)
        await onStage("正在读取公开视频")
        var request = URLRequest(url: playback.url)
        request.setValue(playback.pageURL.absoluteString, forHTTPHeaderField: "Referer")
        let localURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: localURL) }
        do {
            let (file, response) = try await session.download(for: request, delegate: DouyinPublicRequest(onlyPage: false))
            guard let response = response as? HTTPURLResponse,
                  response.statusCode == 200,
                  response.mimeType?.hasPrefix("video/") == true || response.mimeType == "application/octet-stream",
                  let finalURL = response.url, DouyinPublicRequest.isMediaURL(finalURL) else {
                throw DouyinPublicVideoError.downloadFailed
            }
            try FileManager.default.moveItem(at: file, to: localURL)
        } catch {
            try Task.checkCancellation()
            throw DouyinPublicVideoError.downloadFailed
        }

        return try await DouyinVideoProcessor.process(
            videoURL: localURL, sourceURL: watchURL,
            title: playback.title ?? "抖音视频 · \(watchURL.lastPathComponent)",
            onStage: onStage
        )
    }

    private static func resolve(_ url: URL, using session: URLSession) async throws -> URL {
        if let canonical = DouyinVideoLink.canonical(url) { return canonical }
        do {
            let (_, response) = try await session.bytes(
                for: URLRequest(url: url), delegate: DouyinPublicRequest(onlyPage: true)
            )
            if let finalURL = response.url, let canonical = DouyinVideoLink.canonical(finalURL) { return canonical }
        } catch {
            try Task.checkCancellation()
        }
        throw DouyinPublicVideoError.unavailable
    }

    private static func findPlayback(playerURL: URL, watchURL: URL) async throws -> Playback {
        let player = startPage(playerURL)
        let watchPage = startPage(watchURL)
        defer {
            player.stopLoading()
            watchPage.stopLoading()
        }
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(500))
            let watched = await inspect(watchPage, expectedURL: watchURL, allowPageVideo: false)
            if let embedded = await inspect(player, expectedURL: playerURL, allowPageVideo: true), let url = embedded.url {
                return .init(url: url, title: watched?.title ?? embedded.title, pageURL: playerURL)
            }
            if let url = watched?.url {
                return .init(url: url, title: watched?.title, pageURL: watchURL)
            }
        }
        throw DouyinPublicVideoError.unavailable
    }

    private static func startPage(_ url: URL) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768), configuration: configuration)
        page.load(URLRequest(url: url))
        return page
    }

    private static func inspect(
        _ page: WKWebView, expectedURL: URL, allowPageVideo: Bool
    ) async -> (url: URL?, title: String?)? {
        guard !page.isLoading, let pageURL = page.url, pageURL.scheme == "https" else { return nil }
        if allowPageVideo {
            let videoID = { (url: URL) in
                URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "vid" }?.value
            }
            guard pageURL.host == expectedURL.host, pageURL.path == expectedURL.path,
                  videoID(pageURL) == videoID(expectedURL) else { return nil }
        } else {
            guard DouyinVideoLink.canonical(pageURL) == expectedURL else { return nil }
        }
        let script = """
        const meta = name => document.querySelector('meta[property="' + name + '"]')?.content;
        const player = includeVideo ? document.querySelector('video') : null;
        return {
          title: meta('og:title') || document.querySelector('h1')?.innerText || document.title,
          sources: [player?.currentSrc, player?.getAttribute('src'), player?.querySelector('source')?.getAttribute('src'),
                    meta('og:video:secure_url'), meta('og:video:url'), meta('og:video')]
                    .filter(value => value?.trim())
        };
        """
        guard let result = try? await page.callAsyncJavaScript(
            script, arguments: ["includeVideo": allowPageVideo], contentWorld: .defaultClient
        ) as? [String: Any] else { return nil }
        let source = (result["sources"] as? [String] ?? []).compactMap {
            URL(string: $0, relativeTo: pageURL)?.absoluteURL
        }.first { $0 != pageURL && DouyinPublicRequest.isMediaURL($0) }
        let title = (result["title"] as? String)?
            .replacingOccurrences(of: #"\s*[-|｜]\s*抖音\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let genericTitles = ["", "抖音", "抖音视频", "抖音视频播放器", "视频播放器", "抖音精选", "抖音-记录美好生活", "抖音 - 记录美好生活"]
        return (source, title.flatMap { genericTitles.contains($0) ? nil : $0 })
    }
}

private final class DouyinPublicRequest: NSObject, URLSessionDownloadDelegate, Sendable {
    private let onlyPage: Bool

    init(onlyPage: Bool) { self.onlyPage = onlyPage }

    static func isMediaURL(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return false }
        return ["douyinvod.com", "douyin.com", "bytecdn.cn", "bytecdn.com", "amemv.com", "snssdk.com"].contains {
            host == $0 || host.hasSuffix("." + $0)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let allowed = request.url.map { url in
            url.scheme == "https" && (onlyPage ? DouyinVideoLink.isPageURL(url) : Self.isMediaURL(url))
        } ?? false
        completionHandler(allowed ? request : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let limit: Int64 = 500 * 1024 * 1024
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit { downloadTask.cancel() }
    }
}
