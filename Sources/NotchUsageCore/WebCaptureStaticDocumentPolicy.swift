import Foundation

/// Keeps an environment-verification page from being treated as a captured WeChat article.
/// The static response must be successful and already include WeChat's article-body root.
public enum WebCaptureStaticDocumentPolicy {
    public static func accepts(statusCode: Int, html: String) -> Bool {
        guard (200 ... 299).contains(statusCode) else { return false }
        return html.range(of: "id=\"js_content\"", options: .caseInsensitive) != nil
            || html.range(of: "id='js_content'", options: .caseInsensitive) != nil
    }

    /// The response already contains the verified article root. Removing publisher scripts keeps
    /// that snapshot stable when it is loaded into Nexus's invisible DOM extractor.
    public static func scriptFreeDocument(from html: String) -> String {
        let range = NSRange(html.startIndex..., in: html)
        let withoutPairedScripts = pairedScriptExpression.stringByReplacingMatches(
            in: html,
            options: [],
            range: range,
            withTemplate: ""
        )
        let remainingRange = NSRange(withoutPairedScripts.startIndex..., in: withoutPairedScripts)
        return selfClosingScriptExpression.stringByReplacingMatches(
            in: withoutPairedScripts,
            options: [],
            range: remainingRange,
            withTemplate: ""
        )
    }

    private static let pairedScriptExpression = try! NSRegularExpression(
        pattern: "(?is)<script\\b[^>]*>.*?</script\\s*>",
        options: []
    )
    private static let selfClosingScriptExpression = try! NSRegularExpression(
        pattern: "(?is)<script\\b[^>]*/\\s*>",
        options: []
    )
}
