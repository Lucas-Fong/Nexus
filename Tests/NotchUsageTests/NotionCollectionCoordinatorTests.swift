import Foundation
import NotchUsageCore

@MainActor
enum NotionCollectionCoordinatorTests {
    static func run() async {
        await TestCase.run("Notion 收藏协调器：关闭 PicGo 时保留正文图片与封面的原始链接") {
            let coverURL = URL(string: "https://cdn.example.com/cover.jpg")!
            let original = article(coverURL: coverURL)
            let writer = RecordingNotionWriter(fullResult: .success(.fullSaved))
            let coordinator = NotionCollectionCoordinator(writer: writer)

            TestCase.expectEqual(await coordinator.save(original), .savedToNotion)
            TestCase.expectEqual(await writer.fullArticles.first?.nodes, original.nodes)
            TestCase.expectEqual(await writer.fullArticles.first?.metadata.coverURL, coverURL)
            TestCase.expectEqual(await writer.minimumWriteCount, 0)
        }

        await TestCase.run("Notion 收藏协调器：关闭 PicGo 时 Canvas 仅保存链接并清理截图") {
            let root = try CanvasCaptureAsset.makeBatchDirectory()
            let screenshot = root.appendingPathComponent("page-001.png")
            try Data("screenshot".utf8).write(to: screenshot)
            guard let asset = CanvasCaptureAsset(fileURL: screenshot, pageNumber: 1, allowedRoot: root) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let writer = RecordingNotionWriter(fullResult: .success(.fullSaved))
            let coordinator = NotionCollectionCoordinator(writer: writer)

            TestCase.expectEqual(await coordinator.save(canvasArticle([asset])), .savedLinkOnly)
            TestCase.expectEqual(await writer.fullWriteCount, 0)
            TestCase.expectEqual(await writer.minimumWriteCount, 1)
            TestCase.expectEqual(FileManager.default.fileExists(atPath: root.path), false)
        }

        await TestCase.run("Notion 收藏协调器：Canvas 报告页全部转存后才写入，完成后清理截图") {
            let root = try CanvasCaptureAsset.makeBatchDirectory()
            let first = root.appendingPathComponent("page-001.png")
            let second = root.appendingPathComponent("page-002.png")
            try Data("first".utf8).write(to: first)
            try Data("second".utf8).write(to: second)
            guard let firstAsset = CanvasCaptureAsset(fileURL: first, pageNumber: 1, allowedRoot: root),
                  let secondAsset = CanvasCaptureAsset(fileURL: second, pageNumber: 2, allowedRoot: root) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let hostedFirst = URL(string: "https://images.example.net/report-001.png")!
            let hostedSecond = URL(string: "https://images.example.net/report-002.png")!
            let writer = RecordingNotionWriter(fullResult: .success(.fullSaved))
            let coordinator = NotionCollectionCoordinator(
                imageUploader: FixedArticleImageUploader(result: .success([:])),
                canvasAssetUploader: FixedCanvasAssetUploader(result: .success([
                    first: hostedFirst,
                    second: hostedSecond
                ])),
                writer: writer
            )

            TestCase.expectEqual(await coordinator.save(canvasArticle([firstAsset, secondAsset])), .savedToNotion)
            TestCase.expectEqual(await writer.fullWriteCount, 1)
            TestCase.expectEqual(await writer.minimumWriteCount, 0)
            TestCase.expectEqual(await writer.fullArticles.first?.nodes, [
                .image(sourceURL: hostedFirst, alt: "第 1 页"),
                .image(sourceURL: hostedSecond, alt: "第 2 页")
            ])
            TestCase.expectEqual(FileManager.default.fileExists(atPath: root.path), false)
        }

        await TestCase.run("Notion 收藏协调器：Canvas 报告缺少任一页时不写入 Notion") {
            let root = try CanvasCaptureAsset.makeBatchDirectory()
            let first = root.appendingPathComponent("page-001.png")
            let second = root.appendingPathComponent("page-002.png")
            try Data("first".utf8).write(to: first)
            try Data("second".utf8).write(to: second)
            guard let firstAsset = CanvasCaptureAsset(fileURL: first, pageNumber: 1, allowedRoot: root),
                  let secondAsset = CanvasCaptureAsset(fileURL: second, pageNumber: 2, allowedRoot: root) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let writer = RecordingNotionWriter(fullResult: .success(.fullSaved))
            let coordinator = NotionCollectionCoordinator(
                imageUploader: FixedArticleImageUploader(result: .success([:])),
                canvasAssetUploader: FixedCanvasAssetUploader(result: .success([
                    first: URL(string: "https://images.example.net/report-001.png")!
                ])),
                writer: writer
            )

            TestCase.expectEqual(await coordinator.save(canvasArticle([firstAsset, secondAsset])), .failed)
            TestCase.expectEqual(await writer.fullWriteCount, 0)
            TestCase.expectEqual(await writer.minimumWriteCount, 0)
            TestCase.expectEqual(FileManager.default.fileExists(atPath: root.path), false)
        }

        await TestCase.run("Notion 收藏协调器：图床成功后才写完整正文") {
            let sourceImage = URL(string: "https://cdn.example.com/one.jpg")!
            let hostedImage = URL(string: "https://images.example.net/one.jpg")!
            let uploader = FixedArticleImageUploader(result: .success([sourceImage: hostedImage]))
            let writer = RecordingNotionWriter(fullResult: .success(.fullSaved))
            let coordinator = NotionCollectionCoordinator(imageUploader: uploader, writer: writer)

            TestCase.expectEqual(await coordinator.save(article()), .savedToNotion)
            TestCase.expectEqual(await writer.fullWriteCount, 1)
            TestCase.expectEqual(await writer.minimumWriteCount, 0)
        }

        await TestCase.run("Notion 收藏协调器：缺少任一图片时不写入 Notion") {
            let sourceImage = URL(string: "https://cdn.example.com/one.jpg")!
            let hostedImage = URL(string: "https://images.example.net/one.jpg")!
            let uploader = FixedArticleImageUploader(result: .success([sourceImage: hostedImage]))
            let writer = RecordingNotionWriter(fullResult: .success(.fullSaved))
            let errorLog = NexusErrorLog()
            let coordinator = NotionCollectionCoordinator(
                imageUploader: uploader,
                writer: writer,
                onImageUploadFailure: { _ in errorLog.record(.picGoImageUploadFailed) }
            )

            TestCase.expectEqual(await coordinator.save(article(withSecondImage: true)), .failed)
            TestCase.expectEqual(await writer.fullWriteCount, 0)
            TestCase.expectEqual(await writer.minimumWriteCount, 0)
            TestCase.expectEqual(
                errorLog.exportText(now: Date(timeIntervalSince1970: 0)).contains("PicGo 原图转存失败"),
                true
            )
        }

        await TestCase.run("Notion 收藏协调器：图床整体不可用时不写入 Notion") {
            let uploader = FixedArticleImageUploader(result: .failure(.timedOut))
            let writer = RecordingNotionWriter(fullResult: .success(.fullSaved))
            let errorLog = NexusErrorLog()
            let coordinator = NotionCollectionCoordinator(
                imageUploader: uploader,
                writer: writer,
                onImageUploadFailure: { _ in errorLog.record(.picGoImageUploadFailed) }
            )

            TestCase.expectEqual(await coordinator.save(article()), .failed)
            TestCase.expectEqual(await writer.fullWriteCount, 0)
            TestCase.expectEqual(await writer.minimumWriteCount, 0)
            TestCase.expectEqual(
                errorLog.exportText(now: Date(timeIntervalSince1970: 0)).contains("PicGo 原图转存失败"),
                true
            )
        }

        await TestCase.run("Notion 收藏协调器：正文写入失败不虚报为已收藏") {
            let sourceImage = URL(string: "https://cdn.example.com/one.jpg")!
            let hostedImage = URL(string: "https://images.example.net/one.jpg")!
            let uploader = FixedArticleImageUploader(result: .success([sourceImage: hostedImage]))
            let writer = RecordingNotionWriter(fullResult: .failure(.rateLimited))
            let coordinator = NotionCollectionCoordinator(imageUploader: uploader, writer: writer)

            TestCase.expectEqual(await coordinator.save(article()), .failed)
            TestCase.expectEqual(await writer.minimumWriteCount, 0)
        }

        await TestCase.run("Notion 收藏协调器：将安全的 Notion 写入失败分类交给诊断日志") {
            let sourceImage = URL(string: "https://cdn.example.com/one.jpg")!
            let hostedImage = URL(string: "https://images.example.net/one.jpg")!
            let log = NexusErrorLog()
            let task = log.beginCollectionTask(sourceURL: URL(string: "https://example.com/article")!)
            let coordinator = NotionCollectionCoordinator(
                imageUploader: FixedArticleImageUploader(result: .success([sourceImage: hostedImage])),
                writer: RecordingNotionWriter(fullResult: .failure(.rateLimited)),
                onFullWriteFailure: { error in
                    log.record(
                        .notionCollectionWriteFailed,
                        task: task,
                        detail: .notionWriteFailure(error)
                    )
                }
            )

            TestCase.expectEqual(await coordinator.save(article()), .failed)
            TestCase.expectEqual(
                log.exportText(now: Date(timeIntervalSince1970: 0)).contains("失败原因：Notion 请求被限流（429）"),
                true
            )
        }
    }

    private static func article(withSecondImage: Bool = false, coverURL: URL? = nil) -> WebArticle {
        let first = URL(string: "https://cdn.example.com/one.jpg")!
        let nodes: [WebArticleNode] = [
            .paragraph("第一段"),
            .image(sourceURL: first, alt: nil)
        ] + (withSecondImage ? [
            .image(sourceURL: URL(string: "https://cdn.example.com/two.jpg")!, alt: nil)
        ] : []) + [
            .paragraph("第二段")
        ]
        return WebArticle.validated(
            metadata: .init(title: "文章标题", sourceURL: URL(string: "https://example.com/article")!, coverURL: coverURL),
            nodes: nodes
        )!
    }

    private static func canvasArticle(_ assets: [CanvasCaptureAsset]) -> WebArticle {
        WebArticle.validated(
            metadata: .init(title: "Canvas 报告", sourceURL: URL(string: "https://example.com/report")!),
            nodes: assets.map(WebArticleNode.canvasPage)
        )!
    }
}

private struct FixedArticleImageUploader: ArticleImageUploading {
    let result: Result<[URL: URL], PicGoImageUploaderError>

    func upload(images: [URL], referrer: URL) async throws -> [URL: URL] {
        try result.get()
    }
}

private struct FixedCanvasAssetUploader: CanvasCaptureAssetUploading {
    let result: Result<[URL: URL], PicGoImageUploaderError>

    func upload(canvasAssets: [CanvasCaptureAsset]) async throws -> [URL: URL] {
        try result.get()
    }
}

private actor RecordingNotionWriter: NotionPageWriting {
    private let fullResult: Result<NotionWriteOutcome, NotionPageWriterError>
    private(set) var fullWriteCount = 0
    private(set) var minimumWriteCount = 0
    private(set) var fullArticles: [WebArticle] = []

    init(fullResult: Result<NotionWriteOutcome, NotionPageWriterError>) {
        self.fullResult = fullResult
    }

    func writeFull(_ article: WebArticle) async throws -> NotionWriteOutcome {
        fullWriteCount += 1
        fullArticles.append(article)
        return try fullResult.get()
    }

    func writeMinimumLink(article: WebArticle) async throws -> NotionWriteOutcome {
        minimumWriteCount += 1
        return .minimumLinkSaved
    }
}
