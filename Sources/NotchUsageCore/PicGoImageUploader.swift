import Foundation
import ImageIO
import UniformTypeIdentifiers

public protocol PicGoImageDownloading: Sendable {
    func download(imageURL: URL, referrer: URL, destination: URL) async throws
}

/// Nexus always hosts images through its own persistent PicGo Core Worker. There is deliberately
/// no CLI, npx, or PicGo GUI-service fallback in this protocol.
public protocol PicGoImageHosting: Sendable {
    func upload(image: URL, configurationURL: URL) async throws -> URL
}

public protocol ArticleImageUploading: Sendable {
    func upload(images: [URL], referrer: URL) async throws -> [URL: URL]
}

public protocol CanvasCaptureAssetUploading: Sendable {
    func upload(canvasAssets: [CanvasCaptureAsset]) async throws -> [URL: URL]
}

public struct PicGoUploadResult: Equatable, Sendable {
    public let sourceURL: URL
    public let hostedURL: URL

    public init(sourceURL: URL, hostedURL: URL) {
        self.sourceURL = sourceURL
        self.hostedURL = hostedURL
    }
}

struct DownloadedArticleImage: Sendable {
    let sourceURL: URL
    let index: Int
    let localImage: URL
}

public enum PicGoImageUploaderError: Error, Equatable, Sendable {
    case invalidConfiguration
    case invalidArticleURL
    case invalidImageURL
    case downloadFailed
    case timedOut
    case invalidResponse
    case invalidHostedURL
    case cancelled
}

public struct URLSessionPicGoImageDownloader: PicGoImageDownloading, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func download(imageURL: URL, referrer: URL, destination: URL) async throws {
        var request = URLRequest(url: imageURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue(referrer.absoluteString, forHTTPHeaderField: "Referer")
        let (temporaryURL, response) = try await session.download(for: request)
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode) else {
            throw PicGoImageUploaderError.downloadFailed
        }
        try FileManager.default.copyItem(at: temporaryURL, to: destination)
    }
}

/// Downloads article images into a private temporary directory, then submits them to the
/// application-owned PicGo Core Worker one at a time. GitHub's Contents API advances the branch
/// after every image, so source downloads may overlap but hosted-image submissions must not.
public struct PicGoImageUploader: Sendable {
    private let picGoConfigPath: String
    private let batchDownloader: ArticleImageBatchDownloader
    private let imageHost: any PicGoImageHosting
    private let temporaryRoot: URL

    public init(
        picGoConfigPath: String,
        downloader: any PicGoImageDownloading = URLSessionPicGoImageDownloader(),
        imageHost: any PicGoImageHosting = PicGoCoreWorker(),
        temporaryRoot: URL = FileManager.default.temporaryDirectory,
        maximumDownloadAttempts: Int = 3,
        maximumConcurrentDownloads: Int = 3,
        retryDelay: TimeInterval = 0.75
    ) {
        self.picGoConfigPath = picGoConfigPath.trimmingCharacters(in: .whitespacesAndNewlines)
        self.imageHost = imageHost
        self.temporaryRoot = temporaryRoot
        batchDownloader = ArticleImageBatchDownloader(
            downloader: downloader, maximumDownloadAttempts: max(1, maximumDownloadAttempts),
            maximumConcurrentDownloads: max(1, maximumConcurrentDownloads), retryDelay: max(0, retryDelay)
        )
    }

    public func upload(images: [URL], referrer: URL) async throws -> [URL: URL] {
        guard picGoConfigPath.hasPrefix("/") else {
            throw PicGoImageUploaderError.invalidConfiguration
        }
        guard CollectionURLValidator.source(from: referrer.absoluteString) != nil else {
            throw PicGoImageUploaderError.invalidArticleURL
        }
        let uniqueImages = orderedUnique(images)
        guard uniqueImages.allSatisfy({ CollectionURLValidator.source(from: $0.absoluteString) != nil }) else {
            throw PicGoImageUploaderError.invalidImageURL
        }
        guard !uniqueImages.isEmpty else { return [:] }

        let directory = temporaryRoot.appendingPathComponent("Nexus-PicGo-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw PicGoImageUploaderError.downloadFailed
        }
        defer { try? FileManager.default.removeItem(at: directory) }

        let downloadedImages = await batchDownloader.downloadArticleImages(uniqueImages, referrer: referrer, directory: directory)
        guard !Task.isCancelled else { throw PicGoImageUploaderError.cancelled }
        let results = await uploadDownloadedArticleImages(downloadedImages)
        guard !Task.isCancelled else { throw PicGoImageUploaderError.cancelled }
        return Dictionary(uniqueKeysWithValues: results.map { ($0.sourceURL, $0.hostedURL) })
    }

    private func uploadDownloadedArticleImages(
        _ downloadedImages: [DownloadedArticleImage]
    ) async -> [PicGoUploadResult] {
        var results: [PicGoUploadResult] = []
        results.reserveCapacity(downloadedImages.count)
        let configurationURL = URL(fileURLWithPath: picGoConfigPath)
        for downloaded in downloadedImages.sorted(by: { $0.index < $1.index }) {
            guard !Task.isCancelled else { break }
            do {
                let hostedURL = try await imageHost.upload(image: downloaded.localImage, configurationURL: configurationURL)
                guard CollectionURLValidator.source(from: hostedURL.absoluteString) != nil else { continue }
                results.append(.init(sourceURL: downloaded.sourceURL, hostedURL: hostedURL))
            } catch {
                continue
            }
        }
        return results
    }

    public func upload(canvasAssets: [CanvasCaptureAsset]) async throws -> [URL: URL] {
        guard !Task.isCancelled else { throw PicGoImageUploaderError.cancelled }
        let uniqueAssets = orderedUnique(canvasAssets)
        guard !uniqueAssets.isEmpty else { return [:] }
        guard picGoConfigPath.hasPrefix("/") else {
            throw PicGoImageUploaderError.invalidConfiguration
        }

        var results: [PicGoUploadResult] = []
        results.reserveCapacity(uniqueAssets.count)
        let configurationURL = URL(fileURLWithPath: picGoConfigPath)
        for asset in uniqueAssets {
            guard !Task.isCancelled else { throw PicGoImageUploaderError.cancelled }
            do {
                let hostedURL = try await imageHost.upload(image: asset.fileURL, configurationURL: configurationURL)
                guard CollectionURLValidator.source(from: hostedURL.absoluteString) != nil else { continue }
                results.append(.init(sourceURL: asset.fileURL, hostedURL: hostedURL))
            } catch {
                continue
            }
        }
        return Dictionary(uniqueKeysWithValues: results.map { ($0.sourceURL, $0.hostedURL) })
    }

    private func orderedUnique(_ images: [URL]) -> [URL] {
        var seen = Set<URL>()
        return images.filter { seen.insert($0).inserted }
    }

    private func orderedUnique(_ assets: [CanvasCaptureAsset]) -> [CanvasCaptureAsset] {
        var seen = Set<URL>()
        return assets.filter { seen.insert($0.fileURL).inserted }
    }
}

/// Temporary image downloads are shared by the local Obsidian writer and PicGo.
/// This layer never uploads images or reads hosting credentials.
struct ArticleImageBatchDownloader: Sendable {
    let downloader: any PicGoImageDownloading
    let maximumDownloadAttempts: Int
    let maximumConcurrentDownloads: Int
    let retryDelay: TimeInterval

    func downloadArticleImages(
        _ sourceURLs: [URL],
        referrer: URL,
        directory: URL
    ) async -> [DownloadedArticleImage] {
        let uploadTimestamp = Int64(Date().timeIntervalSince1970 * 1_000)
        let uploadBatchID = UUID().uuidString.lowercased()
        return await withTaskGroup(of: DownloadedArticleImage?.self, returning: [DownloadedArticleImage].self) { group in
            let workerCount = min(maximumConcurrentDownloads, sourceURLs.count)
            var nextIndex = 0
            var results: [DownloadedArticleImage] = []
            results.reserveCapacity(sourceURLs.count)

            func enqueue(_ index: Int) {
                let sourceURL = sourceURLs[index]
                group.addTask {
                    do {
                        return try await downloadArticleImage(
                            sourceURL: sourceURL,
                            index: index,
                            referrer: referrer,
                            directory: directory,
                            uploadTimestamp: uploadTimestamp,
                            uploadBatchID: uploadBatchID
                        )
                    } catch {
                        return nil
                    }
                }
            }

            for _ in 0..<workerCount {
                enqueue(nextIndex)
                nextIndex += 1
            }
            while let result = await group.next() {
                if let result { results.append(result) }
                if nextIndex < sourceURLs.count {
                    enqueue(nextIndex)
                    nextIndex += 1
                }
            }
            return results
        }
    }

    private func downloadArticleImage(
        sourceURL: URL,
        index: Int,
        referrer: URL,
        directory: URL,
        uploadTimestamp: Int64,
        uploadBatchID: String
    ) async throws -> DownloadedArticleImage {
        guard !Task.isCancelled else { throw PicGoImageUploaderError.cancelled }
        let baseName = "nexus-\(uploadTimestamp)-\(uploadBatchID)-\(index + 1)"
        let downloadedFile = directory.appendingPathComponent(baseName).appendingPathExtension("download")
        let imageReferrer = XiaohongshuNoteCapture.imageReferrer(for: sourceURL, sourceURL: referrer)
        try await downloadWithRetry(imageURL: sourceURL, referrer: imageReferrer, destination: downloadedFile)
        guard let imageExtension = imageExtension(for: downloadedFile, originalURL: sourceURL) else {
            throw PicGoImageUploaderError.downloadFailed
        }
        let localImage = directory.appendingPathComponent(baseName).appendingPathExtension(imageExtension)
        try FileManager.default.moveItem(at: downloadedFile, to: localImage)
        return .init(sourceURL: sourceURL, index: index, localImage: localImage)
    }

    private func downloadWithRetry(imageURL: URL, referrer: URL, destination: URL) async throws {
        for attempt in 0..<maximumDownloadAttempts {
            guard !Task.isCancelled else { throw PicGoImageUploaderError.cancelled }
            do {
                try await downloader.download(imageURL: imageURL, referrer: referrer, destination: destination)
                return
            } catch is CancellationError {
                throw PicGoImageUploaderError.cancelled
            } catch {
                guard attempt + 1 < maximumDownloadAttempts else { throw PicGoImageUploaderError.downloadFailed }
                if retryDelay > 0 {
                    try await Task.sleep(nanoseconds: UInt64(retryDelay * 1_000_000_000))
                }
            }
        }
        throw PicGoImageUploaderError.downloadFailed
    }

    private func imageExtension(for file: URL, originalURL: URL) -> String? {
        // WeChat CDN paths often end in /0, and even the URL's format hint can be stale.
        if let image = CGImageSourceCreateWithURL(file as CFURL, nil),
           let identifier = CGImageSourceGetType(image),
           let format = UTType(identifier as String),
           format.conforms(to: .image) {
            return format.preferredFilenameExtension
        }
        // ImageIO does not identify SVG on all supported macOS versions.
        return originalURL.pathExtension.lowercased() == "svg" ? "svg" : nil
    }
}

extension PicGoImageUploader: ArticleImageUploading {}
extension PicGoImageUploader: CanvasCaptureAssetUploading {}
