import Foundation

/// Describes how confidently the in-app WebKit extractor identified a content root.
/// `bodyFallback` is intentionally never sufficient for a full article save.
public enum WebContentRootKind: String, Equatable, Sendable {
    case siteSpecific
    case semanticArticle
    case genericCandidate
    case bodyFallback
}

/// Numeric and structural facts emitted by the rendered-DOM extractor. The facts contain no
/// page HTML, cookies, headers, or credentials so Core can make the final save decision safely.
public struct WebContentCaptureDiagnostics: Equatable, Sendable {
    public let rootKind: WebContentRootKind
    public let retainedTextCharacters: Int
    public let retainedBlockCount: Int
    public let droppedNoiseBlockCount: Int
    public let endedAtContentBoundary: Bool
    public let containsTerminalNoise: Bool
    public let rootScore: Int
    public let linkTextRatio: Double
    public let completedCandidateScan: Bool
    /// A WeChat picture page declares its complete slide set before its swiper virtualizes the
    /// visible DOM. A nonzero declaration must be matched exactly before a full save is allowed.
    public let declaredPictureImageCount: Int
    public let resolvedPictureImageCount: Int

    public init(
        rootKind: WebContentRootKind,
        retainedTextCharacters: Int,
        retainedBlockCount: Int,
        droppedNoiseBlockCount: Int,
        endedAtContentBoundary: Bool,
        containsTerminalNoise: Bool,
        rootScore: Int = 0,
        linkTextRatio: Double = 0,
        completedCandidateScan: Bool = true,
        declaredPictureImageCount: Int = 0,
        resolvedPictureImageCount: Int = 0
    ) {
        self.rootKind = rootKind
        self.retainedTextCharacters = max(0, retainedTextCharacters)
        self.retainedBlockCount = max(0, retainedBlockCount)
        self.droppedNoiseBlockCount = max(0, droppedNoiseBlockCount)
        self.endedAtContentBoundary = endedAtContentBoundary
        self.containsTerminalNoise = containsTerminalNoise
        self.rootScore = rootScore
        self.linkTextRatio = min(max(linkTextRatio, 0), 1)
        self.completedCandidateScan = completedCandidateScan
        self.declaredPictureImageCount = max(0, declaredPictureImageCount)
        self.resolvedPictureImageCount = max(0, resolvedPictureImageCount)
    }
}

public enum WebContentCaptureVerdict: Equatable, Sendable {
    case fullArticle
    case linkOnly
}

/// A coarse role assigned by the WebKit script after it has removed structural UI chrome.
/// The role is deliberately independent of a block's text so a sentence mentioning “评论”
/// cannot itself cause a valid article paragraph to disappear.
public enum WebContentBlockRole: Equatable, Sendable {
    case leadingNoise
    case content
    case media
    case terminalNoise
}

/// Shared data and policy for the WebKit capture script and the Core save boundary. Keeping
/// selectors and outcome checks here prevents an untested script-only widening to `body`.
public enum WebContentCapturePolicy {
    public static let genericArticleSelectors = [
        "[itemprop=\"articleBody\"]",
        "article",
        "main",
        "[role=\"main\"]",
        "[class*=\"article\"]",
        "[class*=\"post\"]",
        "[class*=\"entry\"]",
        "[id*=\"article\"]",
        "[id*=\"content\"]",
        "[class*=\"content\"]"
    ]

    public static let structuralNoiseTokens = [
        "nav", "navigation", "header", "footer", "sidebar", "comment", "comments", "related",
        "recommend", "recommendation", "recommendations", "advert", "advertisement", "promo", "toolbar", "menu", "share",
        "download", "qrcode", "qr-code"
    ]

    public static let terminalMarkerTexts = [
        "热门应用推荐", "相关推荐", "相关阅读", "推荐阅读", "热门推荐", "猜你喜欢"
    ]

    /// Short module headings that appear after an article and introduce a separate promotion or
    /// recommendation feed. These describe structure, never a website-specific selector.
    public static let terminalHeadingTexts = [
        "VIP课程推荐", "课程推荐", "内容推荐", "文章推荐", "推荐阅读", "热门推荐", "相关推荐", "相关阅读", "猜你喜欢"
    ]

    public static let javaScriptStructuralNoiseTokenArray = javaScriptArray(structuralNoiseTokens)
    public static let javaScriptTerminalMarkerTextArray = javaScriptArray(terminalMarkerTexts)
    public static let javaScriptTerminalHeadingTextArray = javaScriptArray(terminalHeadingTexts)

    /// A publisher's explicit body root has already passed structural selection. Within that
    /// narrow boundary, `aria-hidden` commonly describes decorative or image-only media rather
    /// than page chrome, so removing it would silently discard the article's visuals.
    public static func preservesAriaHiddenMedia(rootKind: WebContentRootKind) -> Bool {
        rootKind == .siteSpecific
    }

    public static func isTerminalHeading(_ value: String) -> Bool {
        let normalized = value
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard normalized.count <= 16 else { return false }
        return terminalHeadingTexts.contains { marker in
            normalized == marker || normalized.hasSuffix(marker)
        }
    }

    /// A body-only shell can be a security interstitial or a page that is still replacing its
    /// document. Retry it within the session's existing bounded deadline instead of creating a
    /// misleading link-only fallback immediately. A focused short news root is already usable.
    public static func shouldRetryCapture(
        rootKind: WebContentRootKind,
        retainedTextCharacters: Int
    ) -> Bool {
        rootKind == .bodyFallback && retainedTextCharacters < WebCaptureContentPolicy.minimumTextCharacters
    }

    public static func verdict(
        metadata: WebArticleMetadata,
        nodes: [WebArticleNode],
        diagnostics: WebContentCaptureDiagnostics
    ) -> WebContentCaptureVerdict {
        let isStandaloneVideo = nodes.contains { node in
            guard case let .video(sourceURL, _) = node else { return false }
            return sourceURL == metadata.sourceURL
        }
        if isStandaloneVideo {
            return .fullArticle
        }

        guard diagnostics.rootKind != .bodyFallback,
              diagnostics.retainedBlockCount > 0,
              diagnostics.endedAtContentBoundary,
              !diagnostics.containsTerminalNoise else {
            return .linkOnly
        }

        let focusedImageCount = nodes.reduce(into: 0) { count, node in
            if case .image = node { count += 1 }
        }
        if WeChatPicturePageCapturePolicy.isEligible(
            host: metadata.sourceURL.host,
            pictureCount: diagnostics.declaredPictureImageCount
        ) {
            guard diagnostics.resolvedPictureImageCount == diagnostics.declaredPictureImageCount,
                  focusedImageCount == diagnostics.declaredPictureImageCount else {
                return .linkOnly
            }
            return .fullArticle
        }
        if diagnostics.declaredPictureImageCount == 0,
           diagnostics.rootKind == .siteSpecific,
           WeChatPicturePageCapturePolicy.isEligible(
            host: metadata.sourceURL.host,
            pictureCount: focusedImageCount
           ) {
            return .fullArticle
        }

        if diagnostics.rootKind == .genericCandidate {
            guard diagnostics.completedCandidateScan,
                  diagnostics.rootScore >= WebContentRootSelector.minimumGenericArticleScore,
                  diagnostics.linkTextRatio <= WebContentRootSelector.maximumFullArticleLinkTextRatio else {
                return .linkOnly
            }
        }

        let isVerifiedWeChatBody = diagnostics.rootKind == .siteSpecific &&
            WebCaptureUserAgentPolicy.isPublicWeChatArticleURL(metadata.sourceURL) &&
            diagnostics.completedCandidateScan &&
            diagnostics.linkTextRatio <= WebContentRootSelector.maximumFullArticleLinkTextRatio
        let minimumTextCharacters = diagnostics.rootKind == .genericCandidate || isVerifiedWeChatBody
            ? WebCaptureContentPolicy.minimumVerifiedShortTextCharacters
            : WebCaptureContentPolicy.minimumTextCharacters
        guard diagnostics.retainedTextCharacters >= minimumTextCharacters,
              WebCaptureContentPolicy.isLikelyArticle(
                nodes: nodes,
                minimumTextCharacters: minimumTextCharacters
              ) else {
            return .linkOnly
        }
        return .fullArticle
    }

    /// Keeps one contiguous article run: skip preface chrome, begin at the first real text
    /// block, preserve inline media, and stop before a terminal recommendation/promotion area.
    public static func retainedBlockIndices(for roles: [WebContentBlockRole]) -> [Int] {
        guard let start = roles.firstIndex(of: .content) else { return [] }
        var retained: [Int] = []
        for index in roles.indices.dropFirst(start) {
            switch roles[index] {
            case .content, .media:
                retained.append(index)
            case .leadingNoise:
                continue
            case .terminalNoise:
                return retained
            }
        }
        return retained
    }

    private static func javaScriptArray(_ values: [String]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: values),
              let value = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return value
    }
}
