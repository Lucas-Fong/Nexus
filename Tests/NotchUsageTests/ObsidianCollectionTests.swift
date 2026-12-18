import Foundation
import NotchUsageCore

@MainActor
enum ObsidianCollectionTests {
    static func run() async {
        TestCase.run("内测版不预选本机 Obsidian 仓库，查找不建立连接，升级只恢复自己保存的仓库") {
            let f = try Fixture()
            defer { f.clean() }
            let registry = f.root.appendingPathComponent("obsidian")
            try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: false)
            try Data(#"{"vaults":{"a":{"path":"/fixture/vault","open":true}}}"#.utf8)
                .write(to: registry.appendingPathComponent("obsidian.json"))
            let local = FileObsidianCollectionStore(applicationSupportRoot: f.root, edition: .local)
            try local.save(f.config)
            TestCase.expectEqual(local.initialVaultSuggestions(), ["/fixture/vault"])
            let beta = FileObsidianCollectionStore(applicationSupportRoot: f.root, edition: .beta)
            TestCase.expectEqual(beta.initialVaultSuggestions(), [])
            TestCase.expectNil(try beta.load())
            TestCase.expectEqual(beta.suggestedVaults(), ["/fixture/vault"])
            TestCase.expectNil(try beta.load())
            let chosen = ObsidianCollectionConfiguration(vaultPath: f.vault.path, folder: "内测收藏")
            try beta.save(chosen)
            let updated = FileObsidianCollectionStore(applicationSupportRoot: f.root, edition: .beta)
            TestCase.expectEqual(try updated.load(), chosen)
            try updated.clear()
            TestCase.expectNil(try updated.load())
            TestCase.expectEqual(updated.initialVaultSuggestions(), [])
            TestCase.expectEqual(try local.load(), f.config)
        }
        TestCase.run("Obsidian 只建议最近打开的仓库，连接不改变当前收藏去向") {
            let f = try Fixture()
            defer { f.clean() }
            try FileManager.default.createDirectory(at: f.root.appendingPathComponent("obsidian"), withIntermediateDirectories: false)
            try Data(#"{"vaults":{"a":{"path":"/A","ts":2},"b":{"path":"/B","ts":1,"open":true}}}"#.utf8)
                .write(to: f.root.appendingPathComponent("obsidian/obsidian.json"))
            TestCase.expectEqual(f.store.suggestedVaults(), ["/B", "/A"])
            TestCase.expectNil(try f.store.load())
            let destinations = FileCollectionDestinationStore(applicationSupportRoot: f.root)
            try destinations.select(.notion)
            try f.store.save(f.config)
            TestCase.expectEqual(try f.store.load(), f.config)
            TestCase.expectEqual(try destinations.load(), .notion)
            try destinations.select(.obsidian)
            TestCase.expectEqual(try destinations.load(), .obsidian)
            TestCase.expectEqual(CollectionDestination.obsidian.acceptsDrop(cuboxConfigured: true, notionConfigured: true), false)
            TestCase.expectEqual(CollectionDestination.obsidian.acceptsDrop(cuboxConfigured: false, notionConfigured: false, obsidianConfigured: true), true)
            try f.store.clear()
            TestCase.expectNil(try f.store.load())
        }
        TestCase.run("Obsidian 拒绝仓库外路径、隐藏目录和符号链接，不重建离线仓库") {
            let f = try Fixture()
            defer { f.clean() }
            try FileManager.default.createSymbolicLink(at: f.vault.appendingPathComponent("alias"), withDestinationURL: f.root)
            for folder in ["/tmp", ".obsidian", "../out", "a/../out", "a//b", "alias/out", "a\\b", "a/\0b"] {
                TestCase.expectNil(try? f.store.save(.init(vaultPath: f.vault.path, folder: folder)))
            }
            TestCase.expectNil(try? f.store.save(.init(vaultPath: f.root.path)))
            try FileManager.default.removeItem(at: f.vault)
            TestCase.expectNil(try? f.store.save(f.config))
            TestCase.expectEqual(FileManager.default.fileExists(atPath: f.vault.path), false)
        }
        await TestCase.run("Obsidian 保留正文结构与来源，转义元数据和嵌入语法，同名文件不覆盖") {
            let f = try Fixture()
            defer { f.clean() }
            try f.store.save(f.config)
            let article = try f.article([
                .heading(level: 1, text: "正文"),
                .richText(kind: .paragraph, runs: [.init(text: "引用 "), .init(text: "示例", linkURL: f.source)]),
                .paragraph("![[私人笔记]] <script>"),
                .quote("引用文本"), .listItem("列表"), .code(language: "swift", text: "let a = \"~~~\""),
                .video(sourceURL: f.source, title: "视频")
            ])
            let first = try await f.writer.save(article, to: f.config)
            TestCase.expectEqual(first.fileName, "标题 测试.md")
            let url = f.directory.appendingPathComponent(first.fileName)
            let body = try String(contentsOf: url, encoding: .utf8)
            for fragment in [#"title: "../标题: \"测试\"""#, "source: \"https://example.com/a(b)?q=1\"",
                             "author: \"作者\"", "published: \"2026-11-20\"", "clipped:", "## 正文",
                             "引用 [示例](<https://example.com/a(b)?q=1>)", #"!\[\[私人笔记\]\]"#,
                             "> 引用文本", "- 列表", "~~~~swift\nlet a = \"~~~\"\n~~~~", "[视频]"] {
                TestCase.expectEqual(body.contains(fragment) ? fragment : "缺少片段", fragment)
            }
            TestCase.expectEqual(body.contains("![[私人笔记]]"), false)
            try Data("用户补充的笔记".utf8).write(to: url)
            let second = try await f.writer.save(article, to: f.config)
            TestCase.expectEqual(second.fileName, "标题 测试 (2).md")
            TestCase.expectEqual(try String(contentsOf: url, encoding: .utf8), "用户补充的笔记")
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: f.directory.path).count, 2)
        }
        await TestCase.run("Obsidian 图片按内容识别并去重，失败保留原图链接，Canvas 落地并清理临时文件") {
            let f = try Fixture()
            defer { f.clean() }
            try f.store.save(f.config)
            let batch = try CanvasCaptureAsset.makeBatchDirectory()
            defer { CanvasCaptureAsset.removeBatch(at: batch) }
            let page = batch.appendingPathComponent("page.png")
            try ImageStub.png.write(to: page)
            guard let asset = CanvasCaptureAsset(fileURL: page, pageNumber: 1, allowedRoot: batch) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let article = try f.article([
                .image(sourceURL: f.source, alt: "第一张"), .image(sourceURL: f.source, alt: nil),
                .image(sourceURL: URL(string: "https://example.com/broken")!, alt: "缺图"), .canvasPage(asset)
            ])
            let receipt = try await f.writer.save(article, to: f.config)
            let body = try String(contentsOf: f.directory.appendingPathComponent(receipt.fileName), encoding: .utf8)
            TestCase.expectEqual(receipt.externalImageCount, 1)
            TestCase.expectEqual(body.contains("![缺图](<https://example.com/broken>)"), true)
            TestCase.expectEqual(body.components(separatedBy: "](<附件/").count, 4)
            let files = try FileManager.default.contentsOfDirectory(at: f.directory.appendingPathComponent("附件"), includingPropertiesForKeys: nil)
            TestCase.expectEqual(files.count, 2)
            for file in files {
                TestCase.expectEqual(file.pathExtension, "png")
                TestCase.expectEqual(body.contains(file.lastPathComponent), true)
                TestCase.expectEqual(try Data(contentsOf: file), ImageStub.png)
            }
            TestCase.expectEqual(FileManager.default.fileExists(atPath: page.path), false)
        }
        await TestCase.run("Obsidian 不向已断开的仓库或被替换的附件目录写入") {
            let f = try Fixture()
            defer { f.clean() }
            let config = ObsidianCollectionConfiguration(vaultPath: f.vault.path, folder: "")
            try f.store.save(config)
            let article = try f.article([.image(sourceURL: f.source, alt: nil)])
            try FileManager.default.createSymbolicLink(at: f.vault.appendingPathComponent("附件"), withDestinationURL: f.root)
            TestCase.expectNil(try? await f.writer.save(article, to: config))
            try f.store.clear()
            TestCase.expectNil(try? await f.writer.save(f.article([.paragraph("测试")]), to: config))
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: f.vault.path).sorted(), [".obsidian", "附件"])
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: f.root.path).count, 2)
        }
        TestCase.run("Obsidian 结果在底部反馈并提示仍在线的图片") {
            let machine = CollectionDropMachine()
            let result = CollectionSubmissionResult.savedToObsidian(externalImageCount: 2)
            machine.finished(result)
            TestCase.expectEqual(machine.state.showsBottomStatus, true)
            TestCase.expectEqual(machine.state.showsDragOverlay, false)
            TestCase.expectEqual(CollectionDropPresentation(machine.state).title, "已保存到 Obsidian")
            TestCase.expectEqual(CollectionDropPresentation(machine.state).detail, "2 张图片保留原图链接")
            TestCase.expectEqual(NexusTaskLogOutcome(result), .savedToObsidian)
        }
    }

    private struct ImageStub: PicGoImageDownloading {
        static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGNgAAAAAgABSK+kcQAAAABJRU5ErkJggg==")!
        func download(imageURL: URL, referrer: URL, destination: URL) async throws {
            if imageURL.lastPathComponent == "broken" { throw URLError(.timedOut) }
            try Self.png.write(to: destination)
        }
    }

    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = URL(string: "https://example.com/a(b)?q=1")!
        var vault: URL { root.appendingPathComponent("测试 Vault") }
        var config: ObsidianCollectionConfiguration { .init(vaultPath: vault.path, folder: "资料/网页收藏") }
        var directory: URL { vault.appendingPathComponent(config.folder) }
        var store: FileObsidianCollectionStore { .init(applicationSupportRoot: root) }
        var writer: ObsidianArticleWriter { .init(store: store, downloader: ImageStub()) }

        init() throws {
            try FileManager.default.createDirectory(at: vault.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        }

        func clean() { try? FileManager.default.removeItem(at: root) }

        func article(_ nodes: [WebArticleNode]) throws -> WebArticle {
            let metadata = WebArticleMetadata(title: "../标题: \"测试\"", sourceURL: source, author: "作者", publishedAt: "2026-11-20")
            guard let article = WebArticle.validated(metadata: metadata, nodes: nodes) else { throw CocoaError(.fileReadCorruptFile) }
            return article
        }
    }
}
