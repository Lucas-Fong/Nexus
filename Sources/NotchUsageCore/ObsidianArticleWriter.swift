import Darwin
import Foundation

public struct ObsidianArticleWriter: Sendable {
    public struct Receipt: Sendable {
        public let fileName: String
        public let externalImageCount: Int
    }

    private let store: FileObsidianCollectionStore
    private let downloads: ArticleImageBatchDownloader

    public init(store: FileObsidianCollectionStore, downloader: (any PicGoImageDownloading)? = nil) {
        self.store = store
        downloads = ArticleImageBatchDownloader(
            downloader: downloader ?? URLSessionPicGoImageDownloader(session: Self.imageSession),
            maximumDownloadAttempts: 1, maximumConcurrentDownloads: 4, retryDelay: 0
        )
    }

    private static let imageSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration, delegate: ObsidianImageRedirectPolicy(), delegateQueue: nil)
    }()

    public func save(_ article: WebArticle, to configuration: ObsidianCollectionConfiguration) async throws -> Receipt {
        var canvas: [CanvasCaptureAsset] = []
        var sources: [URL] = []
        var seen = Set<URL>()
        for node in article.nodes {
            switch node {
            case let .image(url, _) where seen.insert(url).inserted: sources.append(url)
            case let .canvasPage(asset) where seen.insert(asset.fileURL).inserted: canvas.append(asset)
            default: break
            }
        }
        defer { CanvasCaptureAsset.removeBatch(containing: canvas) }
        try Task.checkCancellation()
        try configuration.validate(folder: configuration.folder)
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("Nexus-Obsidian-\(UUID())")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        let images = await downloads.downloadArticleImages(sources, referrer: article.metadata.sourceURL, directory: staging)
        let rasterImages = images.filter { ["jpg", "jpeg", "png", "gif", "webp", "avif", "bmp"].contains($0.localImage.pathExtension.lowercased()) }
        let assets = rasterImages.map { ($0.sourceURL, $0.localImage) } + canvas.map { ($0.fileURL, $0.fileURL) }
        try Task.checkCancellation()
        guard try configuration.hasSameArticleDestination(as: store.load()) else { throw ObsidianCollectionError.configurationChanged }
        let directory = try configuration.openDirectory(folder: configuration.folder, create: true)
        defer { close(directory) }
        var paths = [URL: String]()
        var attachmentDirectory: Int32 = -1
        defer { if attachmentDirectory >= 0 { close(attachmentDirectory) } }
        do {
            if !assets.isEmpty {
                guard mkdirat(directory, "附件", 0o755) == 0 || errno == EEXIST else { throw ObsidianCollectionError.cannotWrite }
                attachmentDirectory = openat(directory, "附件", O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard attachmentDirectory >= 0 else { throw ObsidianCollectionError.invalidFolder }
                let batch = UUID().uuidString.lowercased()
                for (index, asset) in assets.enumerated() {
                    try Task.checkCancellation()
                    let (source, local) = asset
                    let name = "\(batch)-\(index + 1).\(local.pathExtension)"
                    try ObsidianFileWriter.writeNew(Data(contentsOf: local, options: .mappedIfSafe), in: attachmentDirectory, name: name)
                    paths[source] = "附件/" + name
                }
            }
            let data = try ObsidianMarkdown.render(article, attachments: paths, date: Date())
            try Task.checkCancellation()
            guard try configuration.hasSameArticleDestination(as: store.load()) else { throw ObsidianCollectionError.configurationChanged }
            let fileName = try ObsidianFileWriter.publish(data, title: article.metadata.title, in: directory)
            return Receipt(fileName: fileName, externalImageCount: sources.count - rasterImages.count)
        } catch {
            // Only remove files created for this attempt, never a pre-existing note or directory.
            for path in paths.values { unlinkat(attachmentDirectory, (path as NSString).lastPathComponent, 0) }
            throw error
        }
    }
}

private final class ObsidianImageRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let allowed = request.url.map { CollectionURLValidation.isPublicHTTPSLink($0.absoluteString) } ?? false
        completionHandler(allowed ? request : nil)
    }
}
