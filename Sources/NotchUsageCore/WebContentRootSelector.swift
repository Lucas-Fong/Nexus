import Foundation

/// A redacted, numeric description of a rendered DOM candidate. The capture script calculates
/// these values in WebKit; this type keeps the selection policy independently testable.
public struct WebContentCandidate: Equatable, Sendable {
    public let selector: String
    public let readableCharacterCount: Int
    public let meaningfulBlockCount: Int
    public let semanticPriority: Int
    public let linkTextCharacterCount: Int
    public let metadataSignalCount: Int
    public let isStructuralNoise: Bool

    public init(
        selector: String,
        readableCharacterCount: Int,
        meaningfulBlockCount: Int,
        semanticPriority: Int,
        linkTextCharacterCount: Int = 0,
        metadataSignalCount: Int = 0,
        isStructuralNoise: Bool = false
    ) {
        self.selector = selector
        self.readableCharacterCount = max(0, readableCharacterCount)
        self.meaningfulBlockCount = max(0, meaningfulBlockCount)
        self.semanticPriority = max(0, semanticPriority)
        self.linkTextCharacterCount = max(0, linkTextCharacterCount)
        self.metadataSignalCount = max(0, metadataSignalCount)
        self.isStructuralNoise = isStructuralNoise
    }

    /// Keeps the original test and call-site label source-compatible while callers move to the
    /// more precise structural-noise term.
    public init(
        selector: String,
        readableCharacterCount: Int,
        meaningfulBlockCount: Int,
        semanticPriority: Int,
        isNoise: Bool
    ) {
        self.init(
            selector: selector,
            readableCharacterCount: readableCharacterCount,
            meaningfulBlockCount: meaningfulBlockCount,
            semanticPriority: semanticPriority,
            isStructuralNoise: isNoise
        )
    }

    public var linkTextRatio: Double {
        guard readableCharacterCount > 0 else { return 1 }
        return min(1, Double(linkTextCharacterCount) / Double(readableCharacterCount))
    }
}

/// Ordered semantic DOM roots and the generic fallback policy used by the in-app WebKit
/// extractor. These are page-structure hints, not a per-site parser or browser-profile access.
public enum WebContentRootSelector {
    /// These publisher markup roots are structural identifiers present in the rendered document.
    /// They stay ahead of broad class-name matching so dense rich-text pages do not exhaust the
    /// bounded candidate scan before their article root can be evaluated.
    public static let focusedArticleSelectors = [
        "#js_content",
        "#mp-editor",
        QuestMobileReportCapturePolicy.bodySelector
    ]

    /// Reusable structural names for publishers that place a short article directly in a detail
    /// container instead of wrapping each paragraph in `<p>` tags. Treat these as article roots
    /// before a broad `content` parent can pull recommendations or chrome into the capture.
    public static let directArticleBodySelectors = [
        "[class*=\"article-body\"]",
        "[class*=\"article_body\"]",
        "[class*=\"main-detail\"]",
        "[class*=\"main_detail\"]",
        "[class~=\"all-txt\"]"
    ]

    /// Public semantic structures are hints only. A host name never selects a content root.
    public static let prioritizedSelectors =
        focusedArticleSelectors + directArticleBodySelectors + WebContentCapturePolicy.genericArticleSelectors

    /// `body` is deliberately not a scored candidate: it is only used when no readable article
    /// container exists at all, otherwise navigation and recommendations can overwhelm content.
    public static let bodyFallbackSelector = "body"
    public static let genericCandidateSelectors = ["article", "main", "[role=\"main\"]", "section", "div"]
    public static let minimumReadableCharacters = WebCaptureContentPolicy.minimumTextCharacters
    public static let maximumTextScore = 12_000
    public static let maximumBlockScore = 6_000
    public static let blockScore = 260
    public static let semanticPriorityScore = 2_200
    public static let metadataSignalScore = 700
    public static let linkTextRatioPenalty = 10_000
    public static let noisePenalty = 25_000
    /// A normal short article can be roughly 900 characters across nine content blocks. Its
    /// low link density and metadata signal must be sufficient, while the ratio and structural
    /// noise gates still reject recommendation shells.
    public static let minimumGenericArticleScore = 3_000
    public static let maximumFullArticleLinkTextRatio = 0.55
    public static let stableDOMPollingMilliseconds = 250
    public static let stableDOMQuietWindowMilliseconds = 750
    public static let stableDOMMaximumWaitMilliseconds = 3_000
    /// Security interstitials such as 36Kr's WAF can finish before the verified article
    /// navigation begins. Keep that navigation alive, but always fail safely at this bound.
    public static let verificationNavigationMaximumWaitMilliseconds = 20_000
    public static let maximumGenericCandidates = 160
    public static let candidateEvaluationMaximumMilliseconds = 1_200
    public static let captureWorkMaximumMilliseconds = 2_000

    /// Keep WebKit selector literals derived from their Swift policy source so the runtime script
    /// cannot quietly reintroduce a broad fallback such as `body` into ranked candidates.
    public static let javaScriptSelectorArray = javaScriptArray(prioritizedSelectors)
    public static let javaScriptFocusedArticleSelectorArray = javaScriptArray(focusedArticleSelectors)
    public static let javaScriptDirectArticleBodySelectorArray = javaScriptArray(directArticleBodySelectors)
    public static let javaScriptGenericCandidateSelectorArray = javaScriptArray(genericCandidateSelectors)

    public static func bestCandidate(in candidates: [WebContentCandidate]) -> WebContentCandidate? {
        candidates
            .filter { $0.readableCharacterCount >= minimumReadableCharacters }
            .filter { $0.selector != bodyFallbackSelector }
            .max { score(for: $0) < score(for: $1) }
    }

    public static func score(for candidate: WebContentCandidate) -> Int {
        let textContribution = min(candidate.readableCharacterCount, maximumTextScore)
        let blockContribution = min(candidate.meaningfulBlockCount * blockScore, maximumBlockScore)
        let semanticContribution = candidate.semanticPriority * semanticPriorityScore
        let metadataContribution = candidate.metadataSignalCount * metadataSignalScore
        let linkPenalty = Int(candidate.linkTextRatio * Double(linkTextRatioPenalty))
        let structuralPenalty = candidate.isStructuralNoise ? noisePenalty : 0
        return textContribution + blockContribution + semanticContribution + metadataContribution - linkPenalty - structuralPenalty
    }

    /// Dynamic article pages may add the rest of their content after the first readable block.
    /// Capture only at the bounded deadline so that a short quiet interval cannot truncate them.
    public static func shouldCompleteDOMWait(elapsedMilliseconds: Int) -> Bool {
        elapsedMilliseconds >= stableDOMMaximumWaitMilliseconds
    }

    private static func javaScriptArray(_ selectors: [String]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: selectors),
              let value = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return value
    }
}
