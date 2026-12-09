import Foundation
import NotchUsageCore

@MainActor
enum WebContentCapturePolicyTests {
    static func run() {
        TestCase.run("网页正文策略：完整正文需要明确根节点和结束边界") {
            TestCase.expectEqual(
                WebContentCapturePolicy.verdict(
                    metadata: articleMetadata,
                    nodes: articleNodes,
                    diagnostics: .init(
                        rootKind: .siteSpecific,
                        retainedTextCharacters: 900,
                        retainedBlockCount: 8,
                        droppedNoiseBlockCount: 5,
                        endedAtContentBoundary: true,
                        containsTerminalNoise: false
                    )
                ),
                .fullArticle
            )
        }

        TestCase.run("网页正文策略：body 兜底、终止噪声和短内容只能保存链接") {
            let bodyFallback = WebContentCaptureDiagnostics(
                rootKind: .bodyFallback,
                retainedTextCharacters: 900,
                retainedBlockCount: 8,
                droppedNoiseBlockCount: 0,
                endedAtContentBoundary: true,
                containsTerminalNoise: false
            )
            let terminalNoise = WebContentCaptureDiagnostics(
                rootKind: .genericCandidate,
                retainedTextCharacters: 900,
                retainedBlockCount: 8,
                droppedNoiseBlockCount: 0,
                endedAtContentBoundary: true,
                containsTerminalNoise: true
            )
            let shortContent = WebContentCaptureDiagnostics(
                rootKind: .genericCandidate,
                retainedTextCharacters: 120,
                retainedBlockCount: 2,
                droppedNoiseBlockCount: 0,
                endedAtContentBoundary: true,
                containsTerminalNoise: false
            )

            [bodyFallback, terminalNoise, shortContent].forEach { diagnostics in
                TestCase.expectEqual(
                    WebContentCapturePolicy.verdict(
                        metadata: articleMetadata,
                        nodes: articleNodes,
                        diagnostics: diagnostics
                    ),
                    .linkOnly
                )
            }
        }

        TestCase.run("网页正文策略：正文中提及评论并不等于评论区") {
            let nodes = articleNodes + [.paragraph("这篇文章还解释了为什么评论区不能替代正文内容。")]
            let diagnostics = WebContentCaptureDiagnostics(
                rootKind: .semanticArticle,
                retainedTextCharacters: 960,
                retainedBlockCount: 9,
                droppedNoiseBlockCount: 0,
                endedAtContentBoundary: true,
                containsTerminalNoise: false
            )

            TestCase.expectEqual(
                WebContentCapturePolicy.verdict(
                    metadata: articleMetadata,
                    nodes: nodes,
                    diagnostics: diagnostics
                ),
                .fullArticle
            )
        }

        TestCase.run("网页正文策略：明确正文根保留无障碍隐藏的媒体") {
            TestCase.expectEqual(
                WebContentCapturePolicy.preservesAriaHiddenMedia(rootKind: .siteSpecific),
                true
            )
            TestCase.expectEqual(
                WebContentCapturePolicy.preservesAriaHiddenMedia(rootKind: .genericCandidate),
                false
            )
        }

        TestCase.run("网页正文策略：高质量通用容器可以保存完整正文") {
            let diagnostics = WebContentCaptureDiagnostics(
                rootKind: .genericCandidate,
                retainedTextCharacters: 960,
                retainedBlockCount: 9,
                droppedNoiseBlockCount: 1,
                endedAtContentBoundary: true,
                containsTerminalNoise: false,
                rootScore: 8_200,
                linkTextRatio: 0.08,
                completedCandidateScan: true
            )

            TestCase.expectEqual(
                WebContentCapturePolicy.verdict(
                    metadata: articleMetadata,
                    nodes: articleNodes,
                    diagnostics: diagnostics
                ),
                .fullArticle
            )
        }

        TestCase.run("网页正文策略：接受已确认正文边界的单封面公众号短讯") {
            let metadata = WebArticleMetadata(
                title: "公众号短讯",
                sourceURL: URL(string: "https://mp.weixin.qq.com/s?mid=123")!
            )
            let body = String(repeating: "文", count: 193)
            let cover = URL(string: "https://mmbiz.qpic.cn/mmbiz_jpg/cover/0")!
            for didFinish in [true, false] {
                let diagnostics = WebContentCaptureDiagnostics(
                    rootKind: .siteSpecific,
                    retainedTextCharacters: body.count,
                    retainedBlockCount: 2,
                    droppedNoiseBlockCount: 0,
                    endedAtContentBoundary: true,
                    containsTerminalNoise: false,
                    completedCandidateScan: didFinish,
                    declaredPictureImageCount: 1,
                    resolvedPictureImageCount: 1
                )
                TestCase.expectEqual(
                    WebContentCapturePolicy.verdict(metadata: metadata, nodes: [.image(sourceURL: cover, alt: nil), .paragraph(body)], diagnostics: diagnostics),
                    didFinish ? .fullArticle : .linkOnly
                )
            }
        }

        TestCase.run("网页正文策略：结构明确的短新闻正文不降级") {
            let shortNews = [
                WebArticleNode.paragraph(
                    "北京商报讯（记者何倩）5月27日，北京商报记者获悉，据小红书发布的《视频创作者趋势观察报告》，平台中长视频生态已形成规模化体量，月度发布量突破千万级别，今年4月平台中长视频消费时长同比增长43%。截至目前，小红书月活跃用户已突破4亿，日搜索量高达8亿。"
                )
            ]
            let diagnostics = WebContentCaptureDiagnostics(
                rootKind: .genericCandidate,
                retainedTextCharacters: 166,
                retainedBlockCount: 1,
                droppedNoiseBlockCount: 4,
                endedAtContentBoundary: true,
                containsTerminalNoise: false,
                rootScore: 3_397,
                linkTextRatio: 0,
                completedCandidateScan: true
            )

            TestCase.expectEqual(
                WebContentCapturePolicy.verdict(
                    metadata: articleMetadata,
                    nodes: shortNews,
                    diagnostics: diagnostics
                ),
                .fullArticle
            )
        }

        TestCase.run("网页正文策略：低质量通用容器安全降级为链接") {
            let invalidDiagnostics: [WebContentCaptureDiagnostics] = [
                .init(
                    rootKind: .genericCandidate,
                    retainedTextCharacters: 960,
                    retainedBlockCount: 9,
                    droppedNoiseBlockCount: 0,
                    endedAtContentBoundary: true,
                    containsTerminalNoise: false,
                    rootScore: 300,
                    linkTextRatio: 0.08,
                    completedCandidateScan: true
                ),
                .init(
                    rootKind: .genericCandidate,
                    retainedTextCharacters: 960,
                    retainedBlockCount: 9,
                    droppedNoiseBlockCount: 0,
                    endedAtContentBoundary: true,
                    containsTerminalNoise: false,
                    rootScore: 8_200,
                    linkTextRatio: 0.74,
                    completedCandidateScan: true
                ),
                .init(
                    rootKind: .genericCandidate,
                    retainedTextCharacters: 960,
                    retainedBlockCount: 9,
                    droppedNoiseBlockCount: 0,
                    endedAtContentBoundary: true,
                    containsTerminalNoise: false,
                    rootScore: 8_200,
                    linkTextRatio: 0.08,
                    completedCandidateScan: false
                )
            ]

            invalidDiagnostics.forEach { diagnostics in
                TestCase.expectEqual(
                    WebContentCapturePolicy.verdict(
                        metadata: articleMetadata,
                        nodes: articleNodes,
                        diagnostics: diagnostics
                    ),
                    .linkOnly
                )
            }
        }

        TestCase.run("网页正文策略：独立视频链接保留有效收藏路径") {
            let video = URL(string: "https://media.example.com/interview.mp4")!
            let metadata = WebArticleMetadata(title: "完整访谈", sourceURL: video)
            let diagnostics = WebContentCaptureDiagnostics(
                rootKind: .bodyFallback,
                retainedTextCharacters: 0,
                retainedBlockCount: 1,
                droppedNoiseBlockCount: 0,
                endedAtContentBoundary: true,
                containsTerminalNoise: false
            )

            TestCase.expectEqual(
                WebContentCapturePolicy.verdict(
                    metadata: metadata,
                    nodes: [.video(sourceURL: video, title: "完整访谈")],
                    diagnostics: diagnostics
                ),
                .fullArticle
            )
        }

        TestCase.run("网页正文策略：明确公众号正文根内的图集可作为完整收藏") {
            let firstImage = URL(string: "https://mmbiz.qpic.cn/mmbiz_jpg/example-one/0")!
            let secondImage = URL(string: "https://mmbiz.qpic.cn/mmbiz_jpg/example-two/0")!
            let weChatMetadata = WebArticleMetadata(
                title: "公众号图文",
                sourceURL: URL(string: "https://mp.weixin.qq.com/s/example")!
            )
            let diagnostics = WebContentCaptureDiagnostics(
                rootKind: .siteSpecific,
                retainedTextCharacters: 0,
                retainedBlockCount: 2,
                droppedNoiseBlockCount: 0,
                endedAtContentBoundary: true,
                containsTerminalNoise: false,
                completedCandidateScan: true
            )

            TestCase.expectEqual(
                WebContentCapturePolicy.verdict(
                    metadata: weChatMetadata,
                    nodes: [
                        .image(sourceURL: firstImage, alt: nil),
                        .image(sourceURL: secondImage, alt: nil)
                    ],
                    diagnostics: diagnostics
                ),
                .fullArticle
            )
        }

        TestCase.run("网页正文策略：公众号图集未逐项解析完不能保存不完整页面") {
            let images = (1...11).map { index in
                URL(string: "https://mmbiz.qpic.cn/mmbiz_jpg/example-\(index)/0")!
            }
            let metadata = WebArticleMetadata(
                title: "公众号图集",
                sourceURL: URL(string: "https://mp.weixin.qq.com/s/example")!
            )
            let diagnostics = WebContentCaptureDiagnostics(
                rootKind: .siteSpecific,
                retainedTextCharacters: 0,
                retainedBlockCount: 6,
                droppedNoiseBlockCount: 0,
                endedAtContentBoundary: true,
                containsTerminalNoise: false,
                declaredPictureImageCount: 11,
                resolvedPictureImageCount: 6
            )

            TestCase.expectEqual(
                WebContentCapturePolicy.verdict(
                    metadata: metadata,
                    nodes: images.prefix(6).map { .image(sourceURL: $0, alt: nil) },
                    diagnostics: diagnostics
                ),
                .linkOnly
            )
        }

        TestCase.run("网页正文策略：公众号图集按每页动态声明数量保存") {
            let images = (1...7).map { index in
                URL(string: "https://mmbiz.qpic.cn/mmbiz_jpg/example-\(index)/0")!
            }
            let metadata = WebArticleMetadata(
                title: "公众号图集",
                sourceURL: URL(string: "https://mp.weixin.qq.com/s/example")!
            )
            let diagnostics = WebContentCaptureDiagnostics(
                rootKind: .siteSpecific,
                retainedTextCharacters: 0,
                retainedBlockCount: 7,
                droppedNoiseBlockCount: 0,
                endedAtContentBoundary: true,
                containsTerminalNoise: false,
                declaredPictureImageCount: 7,
                resolvedPictureImageCount: 7
            )

            TestCase.expectEqual(
                WebContentCapturePolicy.verdict(
                    metadata: metadata,
                    nodes: images.map { .image(sourceURL: $0, alt: nil) },
                    diagnostics: diagnostics
                ),
                .fullArticle
            )
        }

        TestCase.run("网页正文策略：非公众号的无文字图片根不能绕过正文校验") {
            let firstImage = URL(string: "https://cdn.example.com/one.jpg")!
            let secondImage = URL(string: "https://cdn.example.com/two.jpg")!
            let diagnostics = WebContentCaptureDiagnostics(
                rootKind: .siteSpecific,
                retainedTextCharacters: 0,
                retainedBlockCount: 2,
                droppedNoiseBlockCount: 0,
                endedAtContentBoundary: true,
                containsTerminalNoise: false,
                completedCandidateScan: true
            )

            TestCase.expectEqual(
                WebContentCapturePolicy.verdict(
                    metadata: articleMetadata,
                    nodes: [
                        .image(sourceURL: firstImage, alt: nil),
                        .image(sourceURL: secondImage, alt: nil)
                    ],
                    diagnostics: diagnostics
                ),
                .linkOnly
            )
        }

        TestCase.run("网页正文策略：普通候选里的图集仍不能绕过正文门槛") {
            let firstImage = URL(string: "https://cdn.example.com/one.jpg")!
            let secondImage = URL(string: "https://cdn.example.com/two.jpg")!
            let diagnostics = WebContentCaptureDiagnostics(
                rootKind: .genericCandidate,
                retainedTextCharacters: 0,
                retainedBlockCount: 2,
                droppedNoiseBlockCount: 0,
                endedAtContentBoundary: true,
                containsTerminalNoise: false,
                rootScore: 8_000,
                linkTextRatio: 0,
                completedCandidateScan: true
            )

            TestCase.expectEqual(
                WebContentCapturePolicy.verdict(
                    metadata: articleMetadata,
                    nodes: [
                        .image(sourceURL: firstImage, alt: nil),
                        .image(sourceURL: secondImage, alt: nil)
                    ],
                    diagnostics: diagnostics
                ),
                .linkOnly
            )
        }

        TestCase.run("网页正文策略：连续正文在推荐区前停止并排除推荐图片") {
            let roles: [WebContentBlockRole] = [
                .leadingNoise,
                .leadingNoise,
                .content,
                .content,
                .media,
                .content,
                .terminalNoise,
                .media
            ]

            TestCase.expectEqual(
                WebContentCapturePolicy.retainedBlockIndices(for: roles),
                [2, 3, 4, 5]
            )
        }

        TestCase.run("网页正文策略：短的推荐模块标题是正文终止边界") {
            TestCase.expectEqual(WebContentCapturePolicy.isTerminalHeading("VIP课程推荐"), true)
            TestCase.expectEqual(WebContentCapturePolicy.isTerminalHeading("本周推荐阅读"), true)
            TestCase.expectEqual(WebContentCapturePolicy.isTerminalHeading("推荐系统在产品中的演进"), false)
        }

        TestCase.run("网页正文策略：空壳页面继续等待渲染，短新闻正文不等待") {
            TestCase.expectEqual(
                WebContentCapturePolicy.shouldRetryCapture(
                    rootKind: .bodyFallback,
                    retainedTextCharacters: 39
                ),
                true
            )
            TestCase.expectEqual(
                WebContentCapturePolicy.shouldRetryCapture(
                    rootKind: .genericCandidate,
                    retainedTextCharacters: 166
                ),
                false
            )
        }
    }

    private static let articleMetadata = WebArticleMetadata(
        title: "示例文章",
        sourceURL: URL(string: "https://example.com/article")!
    )

    private static let articleNodes: [WebArticleNode] = [
        .heading(level: 1, text: "示例文章"),
        .paragraph(String(repeating: "这是经过验证的文章正文，用于确认正文边界和链接降级策略。", count: 14))
    ]
}
