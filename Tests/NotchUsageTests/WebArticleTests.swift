import Foundation
import NotchUsageCore

@MainActor
enum WebArticleTests {
    static func run() {
        TestCase.run("网页元数据：保留微信发布时间、北京时间和日期精度") {
            let source = URL(string: "https://mp.weixin.qq.com/s/article")!
            for value in ["2026年11月30日 18:00", "2026-11-30 18:00", "1796032800", "1796032800000", "2026-11-30T18:00:00+08:00"] {
                TestCase.expectEqual(
                    WebArticleMetadata(title: "文章", sourceURL: source, publishedAt: value).publishedAt,
                    "2026-11-30T10:00:00Z"
                )
            }
            TestCase.expectEqual(WebArticleMetadata(title: "文章", sourceURL: source, publishedAt: "2026-11-30").publishedAt, "2026-11-30")
            TestCase.expectNil(WebArticleMetadata(title: "文章", sourceURL: source, publishedAt: "2026年2月30日 18:00").publishedAt)
            TestCase.expectNil(WebArticleMetadata(title: "文章", sourceURL: source, publishedAt: "2026-02-30").publishedAt)
        }

        TestCase.run("网页正文：头图与正文内链接在图床转存后保留") {
            let source = URL(string: "https://example.com/article")!
            let sourceCover = URL(string: "https://cdn.example.com/cover.jpg")!
            let hostedCover = URL(string: "https://images.example.net/cover.jpg")!
            let citedSource = URL(string: "https://sources.example.net/interview")!
            let article = WebArticle.validated(
                metadata: .init(
                    title: "文章标题",
                    sourceURL: source,
                    coverURL: sourceCover
                ),
                nodes: [
                    .image(sourceURL: sourceCover, alt: "文章头图"),
                    .richText(
                        kind: .paragraph,
                        runs: [
                            .init(text: "来自", linkURL: nil),
                            .init(text: "原始访谈", linkURL: citedSource),
                            .init(text: "的完整方法论。", linkURL: nil)
                        ]
                    )
                ]
            )

            guard let article,
                  let rewritten = article.replacingImageURLs([sourceCover: hostedCover]) else {
                throw CocoaError(.fileReadCorruptFile)
            }

            TestCase.expectEqual(rewritten.metadata.coverURL, hostedCover)
            TestCase.expectEqual(
                rewritten.notionBlockBatches(maximumCharacters: 100, maximumBlocks: 10).flatMap { $0 },
                [
                    .image(externalURL: hostedCover, caption: "文章头图"),
                    .richText(
                        kind: .paragraph,
                        runs: [
                            .init(text: "来自", linkURL: nil),
                            .init(text: "原始访谈", linkURL: citedSource),
                            .init(text: "的完整方法论。", linkURL: nil)
                        ]
                    )
                ]
            )
        }

        TestCase.run("网页正文：替换图床后保持图文原始顺序") {
            let source = URL(string: "https://example.com/article")!
            let firstImage = URL(string: "https://cdn.example.com/first.jpg")!
            let secondImage = URL(string: "https://cdn.example.com/second.jpg")!
            let firstHosted = URL(string: "https://images.example.net/first.jpg")!
            let secondHosted = URL(string: "https://images.example.net/second.jpg")!
            let article = try article(
                source: source,
                nodes: [
                    .heading(level: 2, text: "开场"),
                    .paragraph("第一段"),
                    .image(sourceURL: firstImage, alt: "图一"),
                    .paragraph("第二段"),
                    .image(sourceURL: secondImage, alt: "图二"),
                    .quote("结语")
                ]
            )

            guard let rewritten = article.replacingImageURLs([firstImage: firstHosted, secondImage: secondHosted]) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let blocks = rewritten.notionBlockBatches(maximumCharacters: 100, maximumBlocks: 2).flatMap { $0 }
            TestCase.expectEqual(
                blocks,
                [
                    .heading(level: 2, text: "开场"),
                    .paragraph("第一段"),
                    .image(externalURL: firstHosted, caption: "图一"),
                    .paragraph("第二段"),
                    .image(externalURL: secondHosted, caption: "图二"),
                    .quote("结语")
                ]
            )
        }

        TestCase.run("网页正文：长段落按字符上限切分且不挪动图片") {
            let source = URL(string: "https://example.com/article")!
            let image = URL(string: "https://images.example.net/one.jpg")!
            let article = try article(
                source: source,
                nodes: [
                    .paragraph("abcdefghij"),
                    .image(sourceURL: image, alt: nil),
                    .paragraph("klmnop")
                ]
            )
            TestCase.expectEqual(
                article.notionBlockBatches(maximumCharacters: 4, maximumBlocks: 10).flatMap { $0 },
                [
                    .paragraph("abcd"),
                    .paragraph("efgh"),
                    .paragraph("ij"),
                    .image(externalURL: image, caption: nil),
                    .paragraph("klmn"),
                    .paragraph("op")
                ]
            )
        }

        TestCase.run("网页正文：视频链接按原始位置保留，标题和正文不含 Emoji") {
            let source = URL(string: "https://example.com/article")!
            let video = URL(string: "https://media.example.com/clip.mp4")!
            let article = try article(
                source: source,
                title: "😀 文章标题 ✨",
                nodes: [
                    .paragraph("第一段 🎬"),
                    .video(sourceURL: video, title: "▶️ 访谈视频"),
                    .paragraph("第二段 👍")
                ]
            )

            TestCase.expectEqual(article.metadata.title, "文章标题")
            TestCase.expectEqual(
                article.notionBlockBatches(maximumCharacters: 100, maximumBlocks: 10).flatMap { $0 },
                [
                    .paragraph("第一段"),
                    .link(text: "视频：访谈视频", externalURL: video),
                    .paragraph("第二段")
                ]
            )
        }

        TestCase.run("网页正文：代码块保留换行但移除 Emoji") {
            let source = URL(string: "https://example.com/article")!
            let article = try article(
                source: source,
                nodes: [.code(language: "swift", text: "let value = 1 😀\nprint(value)\n")]
            )

            TestCase.expectEqual(
                article.nodes,
                [.code(language: "swift", text: "let value = 1\nprint(value)")]
            )
        }

        TestCase.run("网页正文：不安全原图被拒绝，缺失的图床映射可仅跳过该图片") {
            let source = URL(string: "https://example.com/article")!
            let localImage = URL(string: "https://127.0.0.1/private.jpg")!
            TestCase.expectNil(
                WebArticle.validated(
                    metadata: .init(title: "文章", sourceURL: source),
                    nodes: [.image(sourceURL: localImage, alt: nil)]
                )
            )

            let externalImage = URL(string: "https://cdn.example.com/visible.jpg")!
            let valid = try article(source: source, nodes: [.image(sourceURL: externalImage, alt: nil)])
            TestCase.expectNil(valid.replacingImageURLs([:]))
            TestCase.expectNil(valid.replacingImageURLs([externalImage: localImage]))
            let textOnly = try article(source: source, nodes: [.paragraph("正文"), .image(sourceURL: externalImage, alt: nil)])
            guard let rewritten = textOnly.replacingImageURLs([:], omittingUnmappedImages: true) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            TestCase.expectEqual(rewritten.nodes, [.paragraph("正文")])
        }

        TestCase.run("网页正文：仅有侧栏图片不能作为完整正文") {
            let avatar = URL(string: "https://cdn.example.com/avatar.png")!
            let badge = URL(string: "https://cdn.example.com/badge.png")!

            TestCase.expectEqual(
                WebCaptureContentPolicy.isLikelyArticle(nodes: [
                    .image(sourceURL: avatar, alt: "博主头像"),
                    .image(sourceURL: badge, alt: "博客等级")
                ]),
                false
            )
        }

        TestCase.run("网页正文：文字与图片混排的文章可作为完整正文") {
            let image = URL(string: "https://cdn.example.com/illustration.png")!
            let body = String(repeating: "这是一段具有完整语义的文章正文，用于验证采集器不会把真正的文章错误降级。", count: 8)

            TestCase.expectEqual(
                WebCaptureContentPolicy.isLikelyArticle(nodes: [
                    .heading(level: 2, text: "文章开场"),
                    .paragraph(body),
                    .image(sourceURL: image, alt: "正文配图")
                ]),
                true
            )
        }

        TestCase.run("网页正文：当前链接本身是视频时可作为收藏正文") {
            let video = URL(string: "https://media.example.com/interview.mp4")!

            TestCase.expectEqual(
                WebCaptureContentPolicy.isLikelyArticle(
                    metadata: .init(title: "完整访谈", sourceURL: video),
                    nodes: [
                    .video(sourceURL: video, title: "完整访谈")
                    ]
                ),
                true
            )
        }

        TestCase.run("网页正文：侧栏嵌入视频不能绕过正文校验") {
            let articleURL = URL(string: "https://example.com/article")!
            let embeddedVideo = URL(string: "https://media.example.com/promo.mp4")!
            let avatar = URL(string: "https://cdn.example.com/avatar.png")!

            TestCase.expectEqual(
                WebCaptureContentPolicy.isLikelyArticle(
                    metadata: .init(title: "文章", sourceURL: articleURL),
                    nodes: [
                        .image(sourceURL: avatar, alt: "博主头像"),
                        .video(sourceURL: embeddedVideo, title: "推荐视频")
                    ]
                ),
                false
            )
        }
    }

    private static func article(
        source: URL,
        title: String = "文章标题",
        nodes: [WebArticleNode]
    ) throws -> WebArticle {
        guard let article = WebArticle.validated(
            metadata: .init(title: title, sourceURL: source),
            nodes: nodes
        ) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return article
    }
}
