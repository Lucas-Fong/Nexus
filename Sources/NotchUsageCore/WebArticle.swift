import Foundation

public struct WebArticleMetadata: Equatable, Sendable {
    public let title: String
    public let sourceURL: URL
    public let siteName: String?
    public let author: String?
    public let publishedAt: String?
    public let summary: String?
    public let iconURL: URL?
    public let coverURL: URL?

    public init(
        title: String,
        sourceURL: URL,
        siteName: String? = nil,
        author: String? = nil,
        publishedAt: String? = nil,
        summary: String? = nil,
        iconURL: URL? = nil,
        coverURL: URL? = nil
    ) {
        self.title = WebArticleTextSanitizer.normalized(title) ?? ""
        self.sourceURL = sourceURL
        self.siteName = Self.normalized(siteName)
        self.author = Self.normalized(author)
        self.publishedAt = WebPublicationDate.normalized(publishedAt, sourceURL: sourceURL)
        self.summary = Self.normalized(summary)
        self.iconURL = iconURL.flatMap { CollectionURLValidator.source(from: $0.absoluteString)?.url }
        self.coverURL = coverURL.flatMap { CollectionURLValidator.source(from: $0.absoluteString)?.url }
    }

    private static func normalized(_ value: String?) -> String? {
        value.flatMap(WebArticleTextSanitizer.normalized)
    }

    fileprivate func replacingCoverURL(_ coverURL: URL?) -> WebArticleMetadata {
        .init(
            title: title,
            sourceURL: sourceURL,
            siteName: siteName,
            author: author,
            publishedAt: publishedAt,
            summary: summary,
            iconURL: iconURL,
            coverURL: coverURL
        )
    }
}

public enum WebPublicationDate {
    public static func normalized(_ value: String?, sourceURL: URL) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }

        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: value) {
            return iso.string(from: date)
        }
        let fractionalISO = ISO8601DateFormatter()
        fractionalISO.formatOptions.insert(.withFractionalSeconds)
        if let date = fractionalISO.date(from: value) {
            return iso.string(from: date)
        }

        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.calendar = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: "Asia/Shanghai")
        local.isLenient = false
        if value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
            local.dateFormat = "yyyy-MM-dd"
            return local.date(from: value).map(local.string(from:))
        }

        guard let host = sourceURL.host?.lowercased(),
              host == "mp.weixin.qq.com" || host == "www.mp.weixin.qq.com" else { return nil }
        if value.range(of: #"^[1-9]\d{9}(?:\d{3})?$"#, options: .regularExpression) != nil,
           let timestamp = Double(value) {
            let seconds = value.count == 13 ? timestamp / 1_000 : timestamp
            return iso.string(from: Date(timeIntervalSince1970: seconds))
        }
        if value.range(of: #"^\d{4}年\d{1,2}月\d{1,2}日$"#, options: .regularExpression) != nil {
            local.dateFormat = "yyyy年M月d日"
            guard let date = local.date(from: value) else { return nil }
            local.dateFormat = "yyyy-MM-dd"
            return local.string(from: date)
        }
        for format in ["yyyy年M月d日 H:mm:ss", "yyyy年M月d日 H:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            local.dateFormat = format
            if let date = local.date(from: value) { return iso.string(from: date) }
        }
        return nil
    }
}

/// One text segment in a captured block. A segment may retain the public HTTPS destination of
/// an inline article citation without turning every citation into a separate Notion block.
public struct WebArticleTextRun: Equatable, Sendable {
    public let text: String
    public let linkURL: URL?

    public init(text: String, linkURL: URL? = nil) {
        self.text = text
        self.linkURL = linkURL
    }
}

public enum WebArticleRichTextBlockKind: Equatable, Sendable {
    case heading(level: Int)
    case paragraph
    case listItem
    case quote
}

public enum WebArticleNode: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case listItem(String)
    case quote(String)
    case richText(kind: WebArticleRichTextBlockKind, runs: [WebArticleTextRun])
    case code(language: String?, text: String)
    case image(sourceURL: URL, alt: String?)
    case canvasPage(CanvasCaptureAsset)
    case video(sourceURL: URL, title: String?)
}

/// Guards the boundary between a rendered page and a full Notion article. A page made only of
/// avatars, badges or other decoration must not be reported as a successfully captured article.
public enum WebCaptureContentPolicy {
    public static let minimumTextCharacters = 200
    /// Short wire-service reports can be complete below the default article threshold. Callers
    /// may use this only after they have independently verified a focused, low-noise root.
    public static let minimumVerifiedShortTextCharacters = 120

    public static func isLikelyArticle(
        nodes: [WebArticleNode],
        minimumTextCharacters: Int = minimumTextCharacters
    ) -> Bool {
        let readableCharacterCount = nodes.reduce(into: 0) { total, node in
            switch node {
            case let .heading(_, text),
                 let .paragraph(text),
                 let .listItem(text),
                 let .quote(text),
                 let .code(_, text):
                total += text.count
            case let .richText(_, runs):
                total += runs.reduce(into: 0) { $0 += $1.text.count }
            case .image, .canvasPage, .video:
                break
            }
        }
        return readableCharacterCount >= max(1, minimumTextCharacters)
    }

    /// A standalone video URL is a valid collection target, but an unrelated embedded video in a
    /// sidebar is not evidence that the surrounding page is article content.
    public static func isLikelyArticle(metadata: WebArticleMetadata, nodes: [WebArticleNode]) -> Bool {
        isLikelyArticle(nodes: nodes) || nodes.contains { node in
            switch node {
            case .canvasPage:
                return true
            case let .video(sourceURL, _):
                return sourceURL == metadata.sourceURL
            default:
                return false
            }
        }
    }
}

public enum NotionPageBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case listItem(String)
    case quote(String)
    case richText(kind: WebArticleRichTextBlockKind, runs: [WebArticleTextRun])
    case code(language: String?, text: String)
    case image(externalURL: URL, caption: String?)
    case notionHostedImage(uploadID: UUID?, caption: String)
    case link(text: String, externalURL: URL)
}

public struct WebArticle: Equatable, Sendable {
    public let metadata: WebArticleMetadata
    public let nodes: [WebArticleNode]

    private init(metadata: WebArticleMetadata, nodes: [WebArticleNode]) {
        self.metadata = metadata
        self.nodes = nodes
    }

    public static func validated(metadata: WebArticleMetadata, nodes: [WebArticleNode]) -> WebArticle? {
        guard isPublicHTTPS(metadata.sourceURL), !metadata.title.isEmpty, !nodes.isEmpty else { return nil }
        let normalizedNodes = nodes.compactMap(normalize)
        guard normalizedNodes.count == nodes.count, !normalizedNodes.isEmpty else { return nil }
        return .init(metadata: metadata, nodes: normalizedNodes)
    }

    /// Rewrites successfully transferred images without changing the order of the surrounding
    /// text. When an individual image could not be transferred, callers may intentionally omit
    /// only that image rather than discard the whole captured article.
    public func replacingImageURLs(
        _ mapping: [URL: URL],
        omittingUnmappedImages: Bool = false
    ) -> WebArticle? {
        let rewrittenMetadata: WebArticleMetadata
        if let coverURL = metadata.coverURL {
            guard let hostedCoverURL = mapping[coverURL], Self.isPublicHTTPS(hostedCoverURL) else {
                return nil
            }
            rewrittenMetadata = metadata.replacingCoverURL(hostedCoverURL)
        } else {
            rewrittenMetadata = metadata
        }
        var rewritten: [WebArticleNode] = []
        rewritten.reserveCapacity(nodes.count)
        for node in nodes {
            guard case let .image(sourceURL, alt) = node else {
                if case let .canvasPage(asset) = node {
                    guard let hostedURL = mapping[asset.fileURL], Self.isPublicHTTPS(hostedURL) else {
                        if omittingUnmappedImages { continue }
                        return nil
                    }
                    rewritten.append(.image(sourceURL: hostedURL, alt: "第 \(asset.pageNumber) 页"))
                } else {
                    rewritten.append(node)
                }
                continue
            }
            guard let hostedURL = mapping[sourceURL], Self.isPublicHTTPS(hostedURL) else {
                if omittingUnmappedImages { continue }
                return nil
            }
            rewritten.append(.image(sourceURL: hostedURL, alt: alt))
        }
        return Self.validated(metadata: rewrittenMetadata, nodes: rewritten)
    }

    /// Every remote image that must be transferred before a complete article can be written.
    /// The cover is first so a capture that lacks an inline head image still gets a stable
    /// Notion cover, while duplicate body references are uploaded only once.
    public var imageURLsForHosting: [URL] {
        var seen = Set<URL>()
        var images: [URL] = []
        if let coverURL = metadata.coverURL, seen.insert(coverURL).inserted {
            images.append(coverURL)
        }
        for node in nodes {
            guard case let .image(sourceURL, _) = node,
                  seen.insert(sourceURL).inserted else {
                continue
            }
            images.append(sourceURL)
        }
        return images
    }

    public func notionBlockBatches(maximumCharacters: Int = 1_800, maximumBlocks: Int = 80) -> [[NotionPageBlock]] {
        let characterLimit = max(1, maximumCharacters)
        let blockLimit = max(1, maximumBlocks)
        let renderedBlocks = nodes.flatMap { node in
            blocks(for: node, maximumCharacters: characterLimit)
        }
        return stride(from: 0, to: renderedBlocks.count, by: blockLimit).map { start in
            Array(renderedBlocks[start..<min(start + blockLimit, renderedBlocks.count)])
        }
    }

    private static func normalize(_ node: WebArticleNode) -> WebArticleNode? {
        switch node {
        case let .heading(level, text):
            guard let text = normalizedText(text) else { return nil }
            return .heading(level: min(max(level, 1), 3), text: text)
        case let .paragraph(text):
            guard let text = normalizedText(text) else { return nil }
            return .paragraph(text)
        case let .listItem(text):
            guard let text = normalizedText(text) else { return nil }
            return .listItem(text)
        case let .quote(text):
            guard let text = normalizedText(text) else { return nil }
            return .quote(text)
        case let .richText(kind, runs):
            guard let runs = normalizedRuns(runs) else { return nil }
            return .richText(kind: normalized(kind), runs: runs)
        case let .code(language, text):
            guard let text = normalizedCode(text) else { return nil }
            return .code(language: normalizedText(language ?? ""), text: text)
        case let .image(sourceURL, alt):
            guard isPublicHTTPS(sourceURL) else { return nil }
            return .image(sourceURL: sourceURL, alt: normalizedText(alt ?? ""))
        case let .canvasPage(asset):
            return .canvasPage(asset)
        case let .video(sourceURL, title):
            guard isPublicHTTPS(sourceURL) else { return nil }
            return .video(sourceURL: sourceURL, title: normalizedText(title ?? ""))
        }
    }

    private static func isPublicHTTPS(_ url: URL) -> Bool {
        CollectionURLValidator.source(from: url.absoluteString) != nil
    }

    private static func normalizedText(_ text: String) -> String? {
        WebArticleTextSanitizer.normalized(text)
    }

    private static func normalizedCode(_ text: String) -> String? {
        WebArticleTextSanitizer.code(text)
    }

    private static func normalized(_ kind: WebArticleRichTextBlockKind) -> WebArticleRichTextBlockKind {
        switch kind {
        case let .heading(level): return .heading(level: min(max(level, 1), 3))
        case .paragraph: return .paragraph
        case .listItem: return .listItem
        case .quote: return .quote
        }
    }

    private static func normalizedRuns(_ runs: [WebArticleTextRun]) -> [WebArticleTextRun]? {
        var normalized: [WebArticleTextRun] = []
        for run in runs {
            guard let text = WebArticleTextSanitizer.inline(run.text) else { continue }
            let linkURL = run.linkURL.flatMap { isPublicHTTPS($0) ? $0 : nil }
            if let last = normalized.last, last.linkURL == linkURL {
                normalized[normalized.count - 1] = .init(text: last.text + text, linkURL: linkURL)
            } else {
                normalized.append(.init(text: text, linkURL: linkURL))
            }
        }
        // Trim only the outside of the block. Spaces next to inline links
        // belong to the sentence and must survive Markdown conversion.
        while normalized.first?.text.allSatisfy(\.isWhitespace) == true { normalized.removeFirst() }
        while normalized.last?.text.allSatisfy(\.isWhitespace) == true { normalized.removeLast() }
        guard let first = normalized.first else { return nil }
        normalized[0] = .init(text: String(first.text.drop(while: \.isWhitespace)), linkURL: first.linkURL)
        let last = normalized[normalized.count - 1]
        normalized[normalized.count - 1] = .init(
            text: String(last.text.reversed().drop(while: \.isWhitespace).reversed()), linkURL: last.linkURL
        )
        return normalized
    }

    func blocks(for node: WebArticleNode, maximumCharacters: Int) -> [NotionPageBlock] {
        switch node {
        case let .heading(level, text):
            return textChunks(text, maximumCharacters: maximumCharacters).map { .heading(level: level, text: $0) }
        case let .paragraph(text):
            return textChunks(text, maximumCharacters: maximumCharacters).map(NotionPageBlock.paragraph)
        case let .listItem(text):
            return textChunks(text, maximumCharacters: maximumCharacters).map(NotionPageBlock.listItem)
        case let .quote(text):
            return textChunks(text, maximumCharacters: maximumCharacters).map(NotionPageBlock.quote)
        case let .richText(kind, runs):
            return Self.richTextChunks(runs, maximumCharacters: maximumCharacters).map {
                .richText(kind: kind, runs: $0)
            }
        case let .code(language, text):
            return textChunks(text, maximumCharacters: maximumCharacters).map { .code(language: language, text: $0) }
        case let .image(sourceURL, alt):
            return [.image(externalURL: sourceURL, caption: alt)]
        case .canvasPage:
            // Canvas pages must be converted to a hosted image by the collection coordinator
            // before the Notion writer can emit blocks.
            return []
        case let .video(sourceURL, title):
            let text = title.map { "视频：\($0)" } ?? "视频：\(sourceURL.absoluteString)"
            return [.link(text: text, externalURL: sourceURL)]
        }
    }

    private func textChunks(_ text: String, maximumCharacters: Int) -> [String] {
        guard text.count > maximumCharacters else { return [text] }
        var remaining = text[...]
        var chunks: [String] = []
        while !remaining.isEmpty {
            let end = remaining.index(remaining.startIndex, offsetBy: maximumCharacters, limitedBy: remaining.endIndex) ?? remaining.endIndex
            chunks.append(String(remaining[..<end]))
            remaining = remaining[end...]
        }
        return chunks
    }

    static func richTextChunks(_ runs: [WebArticleTextRun], maximumCharacters: Int) -> [[WebArticleTextRun]] {
        var chunks: [[WebArticleTextRun]] = []
        var current: [WebArticleTextRun] = []
        var currentCharacterCount = 0
        for run in runs {
            var remaining = run.text[...]
            while !remaining.isEmpty {
                if currentCharacterCount == maximumCharacters {
                    chunks.append(current)
                    current = []
                    currentCharacterCount = 0
                }
                let limit = max(1, maximumCharacters - currentCharacterCount)
                let end = remaining.index(remaining.startIndex, offsetBy: limit, limitedBy: remaining.endIndex) ?? remaining.endIndex
                let piece = String(remaining[..<end])
                current.append(.init(text: piece, linkURL: run.linkURL))
                currentCharacterCount += piece.count
                remaining = remaining[end...]
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }
}

private enum WebArticleTextSanitizer {
    static func normalized(_ value: String) -> String? {
        let sanitized = removingEmoji(from: value)
        let text = sanitized
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func code(_ value: String) -> String? {
        let text = removingEmoji(from: value)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "(?m)[\\t ]+$", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func inline(_ value: String) -> String? {
        let text = removingEmoji(from: value)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return text.isEmpty ? nil : text
    }

    private static func removingEmoji(from value: String) -> String {
        let scalars = Array(value.unicodeScalars)
        let visibleScalars = scalars.enumerated().compactMap { index, scalar -> Unicode.Scalar? in
            isEmoji(scalar, next: scalars[safe: index + 1]) ? nil : scalar
        }
        return String(String.UnicodeScalarView(visibleScalars))
    }

    private static func isEmoji(_ scalar: Unicode.Scalar, next: Unicode.Scalar?) -> Bool {
        if scalar.properties.isEmojiPresentation { return true }
        if scalar.properties.isEmoji, next?.value == 0xFE0F || next?.value == 0x20E3 { return true }
        switch scalar.value {
        case 0x200D, 0x20E3, 0xFE0E, 0xFE0F, 0x1F3FB...0x1F3FF:
            return true
        default:
            return false
        }
    }
}

private extension Array where Element == Unicode.Scalar {
    subscript(safe index: Int) -> Unicode.Scalar? {
        indices.contains(index) ? self[index] : nil
    }
}
