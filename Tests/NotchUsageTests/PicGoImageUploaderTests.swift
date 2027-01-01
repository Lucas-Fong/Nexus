import Foundation
import NotchUsageCore

@MainActor
enum PicGoImageUploaderTests {
    static func run() async {
        await TestCase.run("PicGo Canvas 报告：仅交给 Core Worker，不触发下载") {
            let root = try CanvasCaptureAsset.makeBatchDirectory()
            defer { CanvasCaptureAsset.removeBatch(at: root) }
            let page = root.appendingPathComponent("page-001.png")
            try Data("canvas-page".utf8).write(to: page)
            guard let asset = CanvasCaptureAsset(fileURL: page, pageNumber: 1, allowedRoot: root) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let downloader = RecordingPicGoDownloader()
            let host = RecordingPicGoImageHost(outcomes: [.hosted(URL(string: "https://images.example.net/report-001.png")!)])
            let uploader = makeUploader(temporaryRoot: FileManager.default.temporaryDirectory, downloader: downloader, imageHost: host)

            let mapping = try await uploader.upload(canvasAssets: [asset])

            TestCase.expectEqual(mapping[asset.fileURL], URL(string: "https://images.example.net/report-001.png"))
            TestCase.expectEqual(await downloader.requests, [])
            TestCase.expectEqual(await host.uploads.map(\.imageURL), [page])
        }

        await TestCase.run("PicGo 图片转存：逐图经 Core Worker 上传并传入私有运行时配置") {
            let temporaryRoot = try makeTemporaryRoot()
            defer { try? FileManager.default.removeItem(at: temporaryRoot) }
            let first = URL(string: "https://cdn.example.com/first.jpg")!
            let second = URL(string: "https://cdn.example.com/second.png")!
            let referrer = URL(string: "https://example.com/article")!
            let downloader = RecordingPicGoDownloader()
            let host = RecordingPicGoImageHost(outcomes: [
                .hosted(URL(string: "https://images.example.net/first.jpg")!),
                .hosted(URL(string: "https://images.example.net/second.png")!)
            ])
            let uploader = makeUploader(temporaryRoot: temporaryRoot, downloader: downloader, imageHost: host)

            let mapping = try await uploader.upload(images: [first, second], referrer: referrer)

            TestCase.expectEqual(mapping[first], URL(string: "https://images.example.net/first.jpg"))
            TestCase.expectEqual(mapping[second], URL(string: "https://images.example.net/second.png"))
            TestCase.expectEqual(await downloader.requests, [
                .init(sourceURL: first, referrer: referrer),
                .init(sourceURL: second, referrer: referrer)
            ])
            let uploads = await host.uploads
            TestCase.expectEqual(uploads.count, 2)
            TestCase.expectEqual(uploads.allSatisfy { $0.configurationURL.path == "/safe/picgo.json" }, true)
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: temporaryRoot.path).isEmpty, true)
        }

        await TestCase.run("PicGo 图片转存：向小红书图床发送站点来源，保留原分享链接") {
            let temporaryRoot = try makeTemporaryRoot()
            defer { try? FileManager.default.removeItem(at: temporaryRoot) }
            let note = URL(string: "https://xhslink.com/o/Sample123")!
            let xiaohongshuImage = URL(string: "https://sns-webpic-qc.xhscdn.com/one")!
            let otherImage = URL(string: "https://xhscdn.com.example.net/two.png")!
            let downloader = RecordingPicGoDownloader()
            let host = RecordingPicGoImageHost(outcomes: [
                .hosted(URL(string: "https://images.example.net/first.png")!),
                .hosted(URL(string: "https://images.example.net/second.png")!)
            ])
            let uploader = makeUploader(temporaryRoot: temporaryRoot, downloader: downloader, imageHost: host)

            _ = try await uploader.upload(images: [xiaohongshuImage, otherImage], referrer: note)

            TestCase.expectEqual(await downloader.requests, [
                .init(sourceURL: xiaohongshuImage, referrer: URL(string: "https://www.xiaohongshu.com/")!),
                .init(sourceURL: otherImage, referrer: note)
            ])
        }

        await TestCase.run("PicGo 图片转存：微信无后缀和错误后缀均按文件实际格式命名") {
            let temporaryRoot = try makeTemporaryRoot()
            defer { try? FileManager.default.removeItem(at: temporaryRoot) }
            let images = [
                URL(string: "https://mmbiz.qpic.cn/mmbiz_png/example/0?wx_fmt=jpeg")!,
                URL(string: "https://mmbiz.qpic.cn/mmbiz_png/example.jpg")!
            ]
            let host = RecordingPicGoImageHost(outcomes: [
                .hosted(URL(string: "https://images.example.net/first.png")!),
                .hosted(URL(string: "https://images.example.net/second.png")!)
            ])
            let uploader = makeUploader(temporaryRoot: temporaryRoot, downloader: RecordingPicGoDownloader(), imageHost: host)

            let mapping = try await uploader.upload(images: images, referrer: URL(string: "https://mp.weixin.qq.com/s/article")!)

            TestCase.expectEqual(mapping.count, 2)
            TestCase.expectEqual(await host.uploads.map(\.imageURL.pathExtension), ["png", "png"])
        }

        await TestCase.run("PicGo 图片转存：Core Worker 失败时不退回 CLI") {
            let temporaryRoot = try makeTemporaryRoot()
            defer { try? FileManager.default.removeItem(at: temporaryRoot) }
            let image = URL(string: "https://cdn.example.com/worker-failure.jpg")!
            let host = RecordingPicGoImageHost(outcomes: [.failed])
            let uploader = makeUploader(temporaryRoot: temporaryRoot, downloader: RecordingPicGoDownloader(), imageHost: host)

            let mapping = try await uploader.upload(images: [image], referrer: URL(string: "https://example.com/article")!)

            TestCase.expectNil(mapping[image])
            TestCase.expectEqual(await host.uploads.count, 1)
        }

        await TestCase.run("PicGo 图片转存：三路并发下载，Core Worker 提交保持单路") {
            let temporaryRoot = try makeTemporaryRoot()
            defer { try? FileManager.default.removeItem(at: temporaryRoot) }
            let images = [
                URL(string: "https://cdn.example.com/one.jpg")!,
                URL(string: "https://cdn.example.com/two.jpg")!,
                URL(string: "https://cdn.example.com/three.jpg")!
            ]
            let downloader = ConcurrentPicGoDownloader()
            let host = ConcurrentPicGoImageHost()
            let uploader = PicGoImageUploader(
                picGoConfigPath: "/safe/picgo.json",
                downloader: downloader,
                imageHost: host,
                temporaryRoot: temporaryRoot,
                retryDelay: 0
            )

            let mapping = try await uploader.upload(images: images, referrer: URL(string: "https://example.com/article")!)

            TestCase.expectEqual(mapping.count, 3)
            TestCase.expectEqual(await downloader.maximumConcurrentDownloads, 3)
            TestCase.expectEqual(await host.maximumConcurrentUploads, 1)
        }

        await TestCase.run("PicGo 图片转存：异常和非公开回执只跳过当张图片") {
            let original = URL(string: "https://cdn.example.com/one.jpg")!
            let next = URL(string: "https://cdn.example.com/two.jpg")!
            let host = RecordingPicGoImageHost(outcomes: [
                .hosted(URL(string: "https://127.0.0.1/private.jpg")!),
                .hosted(URL(string: "https://images.example.net/two.jpg")!)
            ])
            let temporaryRoot = try makeTemporaryRoot()
            defer { try? FileManager.default.removeItem(at: temporaryRoot) }
            let uploader = makeUploader(temporaryRoot: temporaryRoot, downloader: RecordingPicGoDownloader(), imageHost: host)

            let mapping = try await uploader.upload(images: [original, next], referrer: URL(string: "https://example.com/article")!)

            TestCase.expectNil(mapping[original])
            TestCase.expectEqual(mapping[next], URL(string: "https://images.example.net/two.jpg"))
        }

        await TestCase.run("PicGo 图片转存：短暂下载失败会重试，再失败也继续后续图片") {
            let temporaryRoot = try makeTemporaryRoot()
            defer { try? FileManager.default.removeItem(at: temporaryRoot) }
            let first = URL(string: "https://cdn.example.com/first.jpg")!
            let second = URL(string: "https://cdn.example.com/second.jpg")!
            let downloader = FlakyPicGoDownloader(failuresBeforeSuccess: [first: 1, second: 3])
            let host = RecordingPicGoImageHost(outcomes: [.hosted(URL(string: "https://images.example.net/first.jpg")!)])
            let uploader = makeUploader(
                temporaryRoot: temporaryRoot,
                downloader: downloader,
                imageHost: host,
                maximumDownloadAttempts: 2
            )

            let mapping = try await uploader.upload(images: [first, second], referrer: URL(string: "https://example.com/article")!)

            TestCase.expectEqual(mapping[first], URL(string: "https://images.example.net/first.jpg"))
            TestCase.expectNil(mapping[second])
            TestCase.expectEqual(await downloader.requests, [first, first, second, second])
            TestCase.expectEqual(await host.uploads.count, 1)
        }

        await TestCase.run("PicGo 图片转存：连续收藏保持唯一临时文件名") {
            let temporaryRoot = try makeTemporaryRoot()
            defer { try? FileManager.default.removeItem(at: temporaryRoot) }
            let first = URL(string: "https://cdn.example.com/first.jpg")!
            let second = URL(string: "https://cdn.example.com/second.jpg")!
            let host = RecordingPicGoImageHost(outcomes: [
                .hosted(URL(string: "https://images.example.net/first.jpg")!),
                .hosted(URL(string: "https://images.example.net/second.jpg")!)
            ])
            let uploader = makeUploader(temporaryRoot: temporaryRoot, downloader: RecordingPicGoDownloader(), imageHost: host)

            _ = try await uploader.upload(images: [first], referrer: URL(string: "https://example.com/first")!)
            _ = try await uploader.upload(images: [second], referrer: URL(string: "https://example.com/second")!)

            let names = await host.uploads.map { $0.imageURL.lastPathComponent }
            TestCase.expectEqual(names.count, 2)
            TestCase.expectEqual(Set(names).count, 2)
        }
    }

    private static func makeUploader(
        temporaryRoot: URL,
        downloader: any PicGoImageDownloading,
        imageHost: any PicGoImageHosting,
        maximumDownloadAttempts: Int = 3,
        maximumConcurrentDownloads: Int = 1
    ) -> PicGoImageUploader {
        .init(
            picGoConfigPath: "/safe/picgo.json",
            downloader: downloader,
            imageHost: imageHost,
            temporaryRoot: temporaryRoot,
            maximumDownloadAttempts: maximumDownloadAttempts,
            maximumConcurrentDownloads: maximumConcurrentDownloads,
            retryDelay: 0
        )
    }

    private static func makeTemporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nexus-PicGoTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}

private struct PicGoHostedImageUpload: Equatable, Sendable {
    let imageURL: URL
    let configurationURL: URL
}

private actor RecordingPicGoImageHost: PicGoImageHosting {
    enum Outcome: Sendable {
        case hosted(URL)
        case failed
    }

    private let outcomes: [Outcome]
    private(set) var uploads: [PicGoHostedImageUpload] = []

    init(outcomes: [Outcome]) {
        self.outcomes = outcomes
    }

    func upload(image: URL, configurationURL: URL) async throws -> URL {
        uploads.append(.init(imageURL: image, configurationURL: configurationURL))
        switch outcomes[uploads.count - 1] {
        case let .hosted(url): return url
        case .failed: throw PicGoCoreWorkerError.requestFailed
        }
    }
}

private struct PicGoDownloadRequest: Equatable, Sendable {
    let sourceURL: URL
    let referrer: URL
}

private actor RecordingPicGoDownloader: PicGoImageDownloading {
    private(set) var requests: [PicGoDownloadRequest] = []

    func download(imageURL: URL, referrer: URL, destination: URL) async throws {
        requests.append(.init(sourceURL: imageURL, referrer: referrer))
        try testPNG.write(to: destination)
    }
}

private actor FlakyPicGoDownloader: PicGoImageDownloading {
    private var remainingFailures: [URL: Int]
    private(set) var requests: [URL] = []

    init(failuresBeforeSuccess: [URL: Int]) {
        remainingFailures = failuresBeforeSuccess
    }

    func download(imageURL: URL, referrer: URL, destination: URL) async throws {
        requests.append(imageURL)
        let remaining = remainingFailures[imageURL, default: 0]
        if remaining > 0 {
            remainingFailures[imageURL] = remaining - 1
            throw URLError(.networkConnectionLost)
        }
        try testPNG.write(to: destination)
    }
}

private actor ConcurrentPicGoImageHost: PicGoImageHosting {
    private var activeUploads = 0
    private(set) var maximumConcurrentUploads = 0

    func upload(image: URL, configurationURL: URL) async throws -> URL {
        activeUploads += 1
        maximumConcurrentUploads = max(maximumConcurrentUploads, activeUploads)
        try await Task.sleep(nanoseconds: 50_000_000)
        activeUploads -= 1
        return URL(string: "https://images.example.net/\(image.lastPathComponent)")!
    }
}

private actor ConcurrentPicGoDownloader: PicGoImageDownloading {
    private var activeDownloads = 0
    private(set) var maximumConcurrentDownloads = 0

    func download(imageURL: URL, referrer: URL, destination: URL) async throws {
        activeDownloads += 1
        maximumConcurrentDownloads = max(maximumConcurrentDownloads, activeDownloads)
        try await Task.sleep(nanoseconds: 50_000_000)
        activeDownloads -= 1
        try testPNG.write(to: destination)
    }
}

private let testPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGNgAAAAAgABSK+kcQAAAABJRU5ErkJggg==")!
