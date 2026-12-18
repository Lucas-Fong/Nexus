import Foundation
import NotchUsageCore
import WebKit

@MainActor
enum WebContentRootSelectorTests {
    static func run() async {
        await TestCase.run("网页正文选择器：QuestMobile 报告保留导语、段落、链接和连续图表，排除侧栏") {
            let view = WKWebView()
            let script = """
            const page = new DOMParser().parseFromString(`
              <app-newest-detail><div class="report">
                <app-hot-report><h3>其他报告</h3><img alt="推荐图"></app-hot-report>
                <div class="cont">
                  <div class="title"><h1>示例报告</h1><div class="dataAndsource">
                    <div class="data"><span>2026-12-11</span></div><div class="source">来源：研究院</div>
                  </div></div>
                  <div class="text"><div class="daoyu">完整导语</div><div>
                    <h3>第一章</h3><h4>1、分节</h4><h4>段落<a href="https://example.org/">出处</a></h4>
                    <h4><img alt="甲"><img alt="乙"></h4><h4>尾段</h4>
                  </div></div>
                </div>
              </div></app-newest-detail>
            `, 'text/html');
            const prepare = \(QuestMobileReportCapturePolicy.prepareBodyJavaScript);
            const root = page.querySelector(\(WebContentRootSelector.javaScriptFocusedArticleSelectorArray).join(','));
            const clone = root.cloneNode(true);
            const report = prepare(root, clone);
            const other = page.querySelector('app-hot-report');
            return [report.title, report.author, report.publishedAt, report.summary,
              ...Array.from(clone.querySelectorAll('p,h1,h2,img,a'), node =>
                node.tagName + ':' + (node.alt || node.textContent)).filter(value => value !== 'P:'),
              String(root.querySelectorAll('h4').length), String(prepare(other, other.cloneNode(true)))];
            """
            let result: [String] = try await withCheckedThrowingContinuation { continuation in
                view.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { result in
                    continuation.resume(with: result.map { $0 as? [String] ?? [] })
                }
            }
            TestCase.expectEqual(result, [
                "示例报告", "研究院", "2026-12-11", "完整导语",
                "P:完整导语", "H1:第一章", "H2:1、分节", "P:段落出处", "A:出处",
                "IMG:甲", "IMG:乙", "P:尾段", "4", "null"
            ])
        }

        TestCase.run("网页正文选择器：语义正文胜过更长的噪声包装容器") {
            let selected = WebContentRootSelector.bestCandidate(in: [
                .init(
                    selector: "body",
                    readableCharacterCount: 18_000,
                    meaningfulBlockCount: 3,
                    semanticPriority: 0,
                    isNoise: true
                ),
                .init(
                    selector: "article",
                    readableCharacterCount: 3_200,
                    meaningfulBlockCount: 18,
                    semanticPriority: 3,
                    isNoise: false
                )
            ])

            TestCase.expectEqual(selected?.selector, "article")
        }

        TestCase.run("网页正文选择器：body 只作兜底，不压过普通正文容器") {
            let selected = WebContentRootSelector.bestCandidate(in: [
                .init(
                    selector: "body",
                    readableCharacterCount: 24_000,
                    meaningfulBlockCount: 48,
                    semanticPriority: 0,
                    isNoise: false
                ),
                .init(
                    selector: "div",
                    readableCharacterCount: 3_600,
                    meaningfulBlockCount: 22,
                    semanticPriority: 0,
                    isNoise: false
                )
            ])

            TestCase.expectEqual(selected?.selector, "div")
            TestCase.expectEqual(WebContentRootSelector.bodyFallbackSelector, "body")
        }

        TestCase.run("网页正文选择器：低链接密度的文章容器胜过更长的推荐外壳") {
            let selected = WebContentRootSelector.bestCandidate(in: [
                .init(
                    selector: "div",
                    readableCharacterCount: 9_600,
                    meaningfulBlockCount: 60,
                    semanticPriority: 0,
                    linkTextCharacterCount: 7_500,
                    metadataSignalCount: 0,
                    isStructuralNoise: false
                ),
                .init(
                    selector: "div",
                    readableCharacterCount: 3_700,
                    meaningfulBlockCount: 22,
                    semanticPriority: 0,
                    linkTextCharacterCount: 110,
                    metadataSignalCount: 2,
                    isStructuralNoise: false
                )
            ])

            TestCase.expectEqual(selected?.readableCharacterCount, 3_700)
        }

        TestCase.run("网页正文选择器：短篇完整文章达到通用质量门槛") {
            let shortArticle = WebContentCandidate(
                selector: "div",
                readableCharacterCount: 900,
                meaningfulBlockCount: 9,
                semanticPriority: 0,
                linkTextCharacterCount: 60,
                metadataSignalCount: 1,
                isStructuralNoise: false
            )

            TestCase.expectEqual(
                WebContentRootSelector.score(for: shortArticle) >= WebContentRootSelector.minimumGenericArticleScore,
                true
            )
        }

        TestCase.run("网页正文选择器：通用候选覆盖语义和普通内容容器") {
            let selectors = WebContentRootSelector.prioritizedSelectors
            TestCase.expectEqual(selectors.contains("article"), true)
            TestCase.expectEqual(selectors.contains("main"), true)
            TestCase.expectEqual(selectors.contains("[id*=\"content\"]"), true)
            TestCase.expectEqual(selectors.contains("[class*=\"content\"]"), true)
            TestCase.expectEqual(WebContentRootSelector.genericCandidateSelectors.contains("div"), true)
            TestCase.expectEqual(selectors.contains(WebContentRootSelector.bodyFallbackSelector), false)
        }

        TestCase.run("网页正文选择器：主详情正文容器不退回宽泛内容外壳") {
            let selectors = WebContentRootSelector.prioritizedSelectors
            TestCase.expectEqual(selectors.contains("[class*=\"main_detail\"]"), true)
            TestCase.expectEqual(selectors.contains("[class*=\"article_body\"]"), true)
            TestCase.expectEqual(selectors.contains("[class~=\"all-txt\"]"), true)
        }

        TestCase.run("网页正文选择器：明确正文根优先于宽泛的样式候选") {
            TestCase.expectEqual(
                Array(WebContentRootSelector.prioritizedSelectors.prefix(2)),
                ["#js_content", "#mp-editor"]
            )
        }

        TestCase.run("网页正文选择器：DOM 稳定等待有明确上限") {
            TestCase.expectEqual(WebContentRootSelector.stableDOMPollingMilliseconds, 250)
            TestCase.expectEqual(WebContentRootSelector.stableDOMQuietWindowMilliseconds, 750)
            TestCase.expectEqual(WebContentRootSelector.stableDOMMaximumWaitMilliseconds, 3_000)
        }

        TestCase.run("网页正文选择器：正文刚出现时仍等待到统一渲染上限") {
            TestCase.expectEqual(
                WebContentRootSelector.shouldCompleteDOMWait(elapsedMilliseconds: 1_750),
                false
            )
            TestCase.expectEqual(
                WebContentRootSelector.shouldCompleteDOMWait(elapsedMilliseconds: 3_000),
                true
            )
        }

        TestCase.run("网页正文选择器：通用候选扫描有数量与耗时上限") {
            TestCase.expectEqual(WebContentRootSelector.maximumGenericCandidates, 160)
            TestCase.expectEqual(WebContentRootSelector.candidateEvaluationMaximumMilliseconds, 1_200)
        }

        TestCase.run("网页正文选择器：保留通用回退，避免只支持单一站点") {
            let selectors = WebContentRootSelector.prioritizedSelectors
            TestCase.expectEqual(selectors.contains("article"), true)
            TestCase.expectEqual(selectors.contains("main"), true)
            TestCase.expectEqual(selectors.contains(WebContentRootSelector.bodyFallbackSelector), false)
            TestCase.expectEqual(WebContentRootSelector.javaScriptSelectorArray.contains("\"body\""), false)
        }

        TestCase.run("网页正文选择器：安全校验页的导航等待有界") {
            TestCase.expectEqual(
                WebContentRootSelector.verificationNavigationMaximumWaitMilliseconds >= 15_000,
                true
            )
            TestCase.expectEqual(
                WebContentRootSelector.verificationNavigationMaximumWaitMilliseconds <= 30_000,
                true
            )
        }
    }
}
