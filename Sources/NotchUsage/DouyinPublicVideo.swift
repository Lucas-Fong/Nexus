import Foundation
import ImageIO
import NotchUsageCore
import UniformTypeIdentifiers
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

    private struct CoverCandidate {
        let url: URL
        let pageURL: URL
    }

    private struct PublicMedia {
        var playback: Playback?
        var covers: [CoverCandidate] = []
    }

    static func prepare(
        shareURL: URL,
        speech: DouyinSpeechRoute,
        onStage: @Sendable (String) async -> Void
    ) async throws -> DouyinVideoNote {
        await onStage("正在打开抖音公开视频")
        let session = publicSession()
        defer { session.finishTasksAndInvalidate() }

        let watchURL = try await resolve(shareURL, using: session)
        let media = try await findMedia(watchURL: watchURL)
        guard let playback = media.playback else { throw DouyinPublicVideoError.unavailable }
        async let coverJPEG = downloadCover(media.covers, using: session)
        await onStage("正在读取公开视频")
        var request = URLRequest(url: playback.url)
        request.setValue(playback.pageURL.absoluteString, forHTTPHeaderField: "Referer")
        let localURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        defer { try? FileManager.default.removeItem(at: localURL) }
        do {
            let (file, response) = try await session.download(for: request, delegate: DouyinPublicRequest(.video))
            guard let response = response as? HTTPURLResponse,
                  response.statusCode == 200,
                  response.mimeType?.hasPrefix("video/") == true || response.mimeType == "application/octet-stream",
                  let finalURL = response.url, DouyinPublicRequest.Kind.video.allows(finalURL) else {
                throw DouyinPublicVideoError.downloadFailed
            }
            try FileManager.default.moveItem(at: file, to: localURL)
        } catch {
            try Task.checkCancellation()
            throw DouyinPublicVideoError.downloadFailed
        }

        return try await DouyinVideoProcessor.process(
            mediaURL: localURL, sourceURL: watchURL,
            title: playback.title ?? "抖音视频 · \(watchURL.lastPathComponent)",
            speech: speech, coverJPEG: coverJPEG, onStage: onStage
        )
    }

    static func coverJPEG(for shareURL: URL?) async -> Data? {
        guard let shareURL else { return nil }
        let session = publicSession()
        defer { session.finishTasksAndInvalidate() }
        guard let watchURL = try? await resolve(shareURL, using: session),
              let media = try? await findMedia(watchURL: watchURL, coverOnly: true) else { return nil }
        return await downloadCover(media.covers, using: session)
    }

    private static func publicSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 180
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }

    private static func resolve(_ url: URL, using session: URLSession) async throws -> URL {
        if let canonical = DouyinVideoLink.canonical(url) { return canonical }
        do {
            let (_, response) = try await session.bytes(
                for: URLRequest(url: url), delegate: DouyinPublicRequest(.page)
            )
            if let finalURL = response.url, let canonical = DouyinVideoLink.canonical(finalURL) { return canonical }
        } catch {
            try Task.checkCancellation()
        }
        throw DouyinPublicVideoError.unavailable
    }

    private static func findMedia(watchURL: URL, coverOnly: Bool = false) async throws -> PublicMedia {
        var playerAddress = URLComponents(string: "https://open.douyin.com/player/video")!
        playerAddress.queryItems = [.init(name: "vid", value: watchURL.lastPathComponent), .init(name: "autoplay", value: "0")]
        let playerURL = playerAddress.url!
        let player = startPage(playerURL)
        let watchPage = startPage(watchURL)
        defer {
            player.stopLoading()
            watchPage.stopLoading()
        }
        var media = PublicMedia()
        var coverPollsRemaining = 3
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(500))
            let watched = await inspect(watchPage, expectedURL: watchURL, allowPageVideo: false)
            let embedded = await inspect(player, expectedURL: playerURL, allowPageVideo: true)
            if let url = embedded?.url {
                media.playback = .init(url: url, title: embedded?.title ?? watched?.title, pageURL: playerURL)
            } else if media.playback == nil, let url = watched?.url {
                media.playback = .init(url: url, title: watched?.title, pageURL: watchURL)
            }
            let covers = (embedded?.covers ?? []) + (watched?.covers ?? [])
            if !covers.isEmpty { media.covers = covers }
            if coverOnly, !media.covers.isEmpty { break }
            if !coverOnly, media.playback != nil {
                if !media.covers.isEmpty || coverPollsRemaining == 0 { break }
                coverPollsRemaining -= 1
            }
        }
        return media
    }

    private static func downloadCover(_ candidates: [CoverCandidate], using session: URLSession) async -> Data? {
        var seen = Set<URL>()
        for cover in candidates where seen.insert(cover.url).inserted {
            guard !Task.isCancelled else { return nil }
            var request = URLRequest(url: cover.url, timeoutInterval: 6)
            request.setValue(cover.pageURL.absoluteString, forHTTPHeaderField: "Referer")
            guard let (file, response) = try? await session.download(
                for: request, delegate: DouyinPublicRequest(.cover)
            ) else { continue }
            defer { try? FileManager.default.removeItem(at: file) }
            guard let response = response as? HTTPURLResponse, response.statusCode == 200,
                  let finalURL = response.url, DouyinPublicRequest.Kind.cover.allows(finalURL),
                  let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  CGImageSourceGetStatus(source) == .statusComplete,
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 1800
                  ] as CFDictionary) else { continue }
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
            if CGImageDestinationFinalize(destination) { return data as Data }
        }
        return nil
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
    ) async -> (url: URL?, title: String?, covers: [CoverCandidate])? {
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
        let script = #"""
        const meta = name => document.querySelector('meta[property="' + name + '"], meta[name="' + name + '"]')?.content;
        const player = includeVideo ? document.querySelector('video') : null;
        const poster = includeVideo ? document.querySelector('.xgplayer-poster') : null;
        const posterURL = poster ? getComputedStyle(poster).backgroundImage.match(/^url\(["']?(.*?)["']?\)$/)?.[1] : null;
        const workDescription = includeVideo ? document.querySelector('.video-info-container .video-desc')?.innerText : null;
        return {
          titles: [workDescription, meta('og:title'), document.querySelector('h1')?.innerText, document.title]
                    .filter(value => value?.trim()),
          sources: [player?.currentSrc, player?.getAttribute('src'), player?.querySelector('source')?.getAttribute('src'),
                    meta('og:video:secure_url'), meta('og:video:url'), meta('og:video')]
                    .filter(value => value?.trim()),
          covers: [posterURL, player?.getAttribute('poster'), meta('og:image:secure_url'),
                   meta('og:image'), meta('og:image:url'), meta('twitter:image')]
                    .filter(value => value?.trim())
        };
        """#
        guard let result = try? await page.callAsyncJavaScript(
            script, arguments: ["includeVideo": allowPageVideo], contentWorld: .defaultClient
        ) as? [String: Any] else { return nil }
        let source = (result["sources"] as? [String] ?? []).compactMap {
            URL(string: $0, relativeTo: pageURL)?.absoluteURL
        }.first { $0 != pageURL && DouyinPublicRequest.Kind.video.allows($0) }
        let title = (result["titles"] as? [String] ?? []).compactMap(DouyinVideoLink.workTitle).first
        let covers = (result["covers"] as? [String] ?? []).compactMap { value -> CoverCandidate? in
            guard let url = URL(string: value, relativeTo: pageURL)?.absoluteURL,
                  DouyinPublicRequest.Kind.cover.allows(url) else { return nil }
            return .init(url: url, pageURL: pageURL)
        }
        return (source, title, covers)
    }
}

private final class DouyinPublicRequest: NSObject, URLSessionDownloadDelegate, Sendable {
    enum Kind: Sendable {
        case page, video, cover

        func allows(_ url: URL) -> Bool {
            guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
                  let host = url.host?.lowercased() else { return false }
            let domains: [String]
            switch self {
            case .page: return DouyinVideoLink.isPageURL(url)
            case .video: domains = ["douyinvod.com", "douyin.com", "bytecdn.cn", "bytecdn.com", "amemv.com", "snssdk.com"]
            case .cover: domains = ["douyinpic.com", "byteimg.com", "douyincdn.com", "douyin.com", "iesdouyin.com"]
            }
            return domains.contains { host == $0 || host.hasSuffix("." + $0) }
        }

        var downloadLimit: Int64 { self == .cover ? 8 * 1024 * 1024 : 500 * 1024 * 1024 }
    }

    private let kind: Kind

    init(_ kind: Kind) { self.kind = kind }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let allowed = request.url.map(kind.allows) ?? false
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
        let limit = kind.downloadLimit
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit { downloadTask.cancel() }
    }
}
