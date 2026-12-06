import Foundation
import NotchUsageCore

@MainActor
enum IfengArticleURLResolverTests {
    static func run() {
        TestCase.run("凤凰网空壳链接仅重试同文章的官方公开镜像") {
            let source = URL(string: "https://i.ifeng.com/c/8viD5NKFzAY?from=share")!

            TestCase.expectEqual(
                IfengArticleURLResolver.captureCandidates(for: source),
                [
                    source,
                    URL(string: "https://hainan.ifeng.com/c/8viD5NKFzAY")!
                ]
            )
        }

        TestCase.run("凤凰网镜像重试不扩展到其他域名或路径") {
            let publicMirror = URL(string: "https://hainan.ifeng.com/c/8viD5NKFzAY")!
            let unrelatedPath = URL(string: "https://i.ifeng.com/other/8viD5NKFzAY")!

            TestCase.expectEqual(IfengArticleURLResolver.captureCandidates(for: publicMirror), [publicMirror])
            TestCase.expectEqual(IfengArticleURLResolver.captureCandidates(for: unrelatedPath), [unrelatedPath])
        }
    }
}
