import Foundation

/// Chooses a transferable image address from a page's eager and lazy-load candidates.
/// A rendered page may retain a data URI in `src` while keeping the real image URL in
/// a data attribute, so callers must validate each candidate before accepting it.
public enum WebImageSourceSelector {
    public static let lazyLoadAttributeNames = [
        "data-src",
        "data-srcset",
        "data-original",
        "data-original-src",
        "data-actualsrc",
        "data-lazy-src",
        "data-croporisrc",
        "data-url"
    ]

    public static var javaScriptLazyLoadAttributeArray: String {
        let quoted = lazyLoadAttributeNames.map { "\"\($0)\"" }.joined(separator: ",")
        return "[\(quoted)]"
    }

    /// Kept alongside the Swift parser below so the rendered-DOM collector can recognise the
    /// same inline CSS image sources as its preflight tests. Publisher rich text often uses a
    /// background image on a section instead of an `<img>` tag.
    public static let javaScriptBackgroundImageURLRegularExpression = #"/url\(\s*['\"]?([^'\")\s]+)['\"]?\s*\)/gi"#

    // Use whitespace or a srcset descriptor to distinguish a separator from an image URL comma.
    private static let sourceSetSeparator = #"\s+[0-9.]+[wx]\s*,\s*|,\s+"#
    public static let javaScriptSourceSetSeparator = "/\(sourceSetSeparator)/"

    public static func firstPublicHTTPS(_ candidates: [String]) -> String? {
        for candidate in candidates {
            for source in imageSourceCandidates(in: candidate) {
                guard let url = URL(string: source), url.scheme?.lowercased() == "https" else {
                    continue
                }
                return url.absoluteString
            }
        }
        return nil
    }

    /// Returns each public image URL declared by CSS such as
    /// `background-image: url('https://…')`. The caller retains document order.
    public static func publicHTTPSURLs(inCSSBackground value: String) -> [String] {
        guard let expression = try? NSRegularExpression(
            pattern: #"url\(\s*['\"]?([^'\")\s]+)['\"]?\s*\)"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        var urls: [String] = []
        var seen = Set<String>()
        for match in expression.matches(in: value, range: range) {
            guard let capturedRange = Range(match.range(at: 1), in: value) else { continue }
            let candidate = String(value[capturedRange])
            guard let url = URL(string: candidate), url.scheme?.lowercased() == "https" else { continue }
            if seen.insert(url.absoluteString).inserted {
                urls.append(url.absoluteString)
            }
        }
        return urls
    }

    /// A 1×1 image is conventionally an analytics pixel, not article media. Unknown dimensions
    /// are retained because many genuine publisher images do not declare their intrinsic size.
    public static func isTrackingPixel(width: Int?, height: Int?) -> Bool {
        guard let width, let height else { return false }
        return width > 0 && height > 0 && width <= 1 && height <= 1
    }

    /// Lazy-loaded publisher images often render a 1×1 placeholder while their real HTTPS
    /// address is already declared in `data-src` or a sibling field. Only discard the pixel when
    /// no declared public source can replace it.
    public static func shouldDiscardTrackingPixel(
        width: Int?,
        height: Int?,
        hasDeclaredPublicSource: Bool
    ) -> Bool {
        isTrackingPixel(width: width, height: height) && !hasDeclaredPublicSource
    }

    /// `srcset` values are a list of `URL descriptor` entries, not one URL.  Pull the first
    /// candidate out before validating so a lazy image is not silently skipped as an invalid URL.
    private static func imageSourceCandidates(in value: String) -> [String] {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard trimmed.contains(",") || trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil else {
            return [trimmed]
        }
        return trimmed
            .replacingOccurrences(of: sourceSetSeparator, with: "\n", options: .regularExpression)
            .split(separator: "\n")
            .compactMap { entry in
                entry
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .split(whereSeparator: { $0.isWhitespace })
                    .first
                    .map(String.init)
            }
    }
}
