import Foundation

/// Saves a captured article with its original image URLs or with the configured image uploader.
/// Local Canvas screenshots require hosting to become Notion image blocks.
public struct NotionCollectionCoordinator: Sendable {
    private let imageUploader: (any ArticleImageUploading)?
    private let canvasAssetUploader: (any CanvasCaptureAssetUploading)?
    private let writer: any NotionPageWriting
    private let onImageUploadStarted: @Sendable (Int) -> Void
    private let onImageUploadSucceeded: @Sendable (Int) -> Void
    private let onImageUploadFailure: @Sendable (Int) -> Void
    private let onFullWriteFailure: @Sendable (NotionPageWriterError) -> Void

    public init(
        imageUploader: (any ArticleImageUploading)? = nil,
        canvasAssetUploader: (any CanvasCaptureAssetUploading)? = nil,
        writer: any NotionPageWriting,
        onImageUploadStarted: @escaping @Sendable (Int) -> Void = { _ in },
        onImageUploadSucceeded: @escaping @Sendable (Int) -> Void = { _ in },
        onImageUploadFailure: @escaping @Sendable (Int) -> Void = { _ in },
        onFullWriteFailure: @escaping @Sendable (NotionPageWriterError) -> Void = { _ in }
    ) {
        self.imageUploader = imageUploader
        self.canvasAssetUploader = canvasAssetUploader
        self.writer = writer
        self.onImageUploadStarted = onImageUploadStarted
        self.onImageUploadSucceeded = onImageUploadSucceeded
        self.onImageUploadFailure = onImageUploadFailure
        self.onFullWriteFailure = onFullWriteFailure
    }

    public func save(_ article: WebArticle) async -> CollectionSubmissionResult {
        let canvasAssets = article.nodes.compactMap { node -> CanvasCaptureAsset? in
            guard case let .canvasPage(asset) = node else { return nil }
            return asset
        }
        if !canvasAssets.isEmpty {
            return await saveCanvasReport(article, assets: canvasAssets)
        }
        let originalImages = article.imageURLsForHosting
        if let imageUploader, !originalImages.isEmpty {
            do {
                onImageUploadStarted(originalImages.count)
                let mapping = try await imageUploader.upload(images: originalImages, referrer: article.metadata.sourceURL)
                guard originalImages.allSatisfy({ mapping[$0] != nil }),
                      let rewritten = article.replacingImageURLs(mapping, omittingUnmappedImages: false) else {
                    onImageUploadFailure(originalImages.count)
                    return .failed
                }
                onImageUploadSucceeded(originalImages.count)
                return await saveFull(rewritten)
            } catch {
                onImageUploadFailure(originalImages.count)
                return .failed
            }
        }
        return await saveFull(article)
    }

    private func saveCanvasReport(
        _ article: WebArticle,
        assets: [CanvasCaptureAsset]
    ) async -> CollectionSubmissionResult {
        defer { CanvasCaptureAsset.removeBatch(containing: assets) }
        guard imageUploader != nil || canvasAssetUploader != nil else {
            return await saveMinimumLink(article)
        }
        guard let canvasAssetUploader else {
            onImageUploadFailure(assets.count)
            return .failed
        }
        do {
            onImageUploadStarted(assets.count)
            let mapping = try await canvasAssetUploader.upload(canvasAssets: assets)
            guard assets.allSatisfy({ mapping[$0.fileURL] != nil }),
                  let rewritten = article.replacingImageURLs(mapping) else {
                onImageUploadFailure(assets.count)
                return .failed
            }
            onImageUploadSucceeded(assets.count)
            return await saveFull(rewritten)
        } catch {
            onImageUploadFailure(assets.count)
            return .failed
        }
    }

    private func saveFull(_ article: WebArticle) async -> CollectionSubmissionResult {
        do {
            guard try await writer.writeFull(article) == .fullSaved else {
                onFullWriteFailure(.verificationFailed)
                return .failed
            }
            return .savedToNotion
        } catch let error as NotionPageWriterError {
            onFullWriteFailure(error)
            return .failed
        } catch {
            onFullWriteFailure(.transportFailed)
            return .failed
        }
    }

    private func saveMinimumLink(_ article: WebArticle) async -> CollectionSubmissionResult {
        do {
            return try await writer.writeMinimumLink(article: article) == .minimumLinkSaved ? .savedLinkOnly : .failed
        } catch {
            return .failed
        }
    }
}
