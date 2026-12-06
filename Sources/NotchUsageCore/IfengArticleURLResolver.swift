import Foundation

/// Provides one narrowly scoped public fallback for Phoenix mobile share links that return an
/// empty document to a clean in-app WebKit session. The original URL always remains first and is
/// the one retained as the collection source; this merely supplies a public rendering endpoint.
public enum IfengArticleURLResolver {
    private static let mobileHost = "i.ifeng.com"
    private static let publicArticleHost = "hainan.ifeng.com"

    public static func captureCandidates(for sourceURL: URL) -> [URL] {
        guard sourceURL.scheme?.lowercased() == "https",
              sourceURL.host?.lowercased() == mobileHost,
              let articleID = articleID(in: sourceURL),
              let fallback = URL(string: "https://\(publicArticleHost)/c/\(articleID)") else {
            return [sourceURL]
        }
        return [sourceURL, fallback]
    }

    private static func articleID(in url: URL) -> String? {
        let components = url.path.split(separator: "/", omittingEmptySubsequences: true)
        guard components.count == 2,
              components[0] == "c" else {
            return nil
        }
        let candidate = String(components[1])
        guard candidate.range(of: "^[A-Za-z0-9]{8,32}$", options: .regularExpression) != nil else {
            return nil
        }
        return candidate
    }
}
