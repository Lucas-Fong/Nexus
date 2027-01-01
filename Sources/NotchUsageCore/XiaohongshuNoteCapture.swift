import Foundation

public enum XiaohongshuNoteCapture {
    // The note detail payload contains every carousel image, including slides WebKit has not rendered.
    public static let javaScript = """
    const note = window.__INITIAL_STATE__?.note?.noteDetailMap?.[noteID]?.note;
    if (!note || !Array.isArray(note.imageList)) return null;
    return {
      id: note.noteId || noteID,
      title: note.title || '',
      description: note.desc || '',
      author: note.user?.nickname || '',
      publishedAt: Number.isFinite(note.time) ? note.time : 0,
      images: note.imageList.map(image =>
        image?.urlDefault || image?.infoList?.find(info => info?.imageScene === 'WB_DFT')?.url
          || image?.url || '')
    };
    """

    public static func article(
        from value: Any?,
        noteURL: URL,
        sourceURL: URL
    ) -> WebArticle? {
        guard let payload = value as? [String: Any],
              let noteID = XiaohongshuNoteLink.noteID(in: noteURL),
              XiaohongshuNoteLink.isNoteSource(sourceURL),
              XiaohongshuNoteLink.noteID(in: sourceURL).map({ $0 == noteID }) ?? true,
              (payload["id"] as? String)?.lowercased() == noteID,
              let description = payload["description"] as? String,
              let declaredImages = payload["images"] as? [String] else { return nil }
        let imageURLs = declaredImages.compactMap(imageURL)
        guard imageURLs.count == declaredImages.count else { return nil }

        let paragraphs = description.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let title = (payload["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let articleTitle = title.flatMap { $0.isEmpty ? nil : $0 }
            ?? paragraphs.first.map { String($0.prefix(64)) }
        guard let articleTitle, !paragraphs.isEmpty || !imageURLs.isEmpty else { return nil }

        let publishedAt = (payload["publishedAt"] as? Double).flatMap { milliseconds in
            guard milliseconds.isFinite, (1_000_000_000_000..<10_000_000_000_000).contains(milliseconds) else {
                return nil as String?
            }
            return ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: milliseconds / 1_000))
        }
        let metadata = WebArticleMetadata(
            title: articleTitle,
            sourceURL: sourceURL,
            siteName: "小红书",
            author: payload["author"] as? String,
            publishedAt: publishedAt,
            coverURL: imageURLs.first
        )
        let nodes = paragraphs.map(WebArticleNode.paragraph) + imageURLs.map {
            WebArticleNode.image(sourceURL: $0, alt: nil)
        }
        return WebArticle.validated(metadata: metadata, nodes: nodes)
    }

    static func imageReferrer(for imageURL: URL, sourceURL: URL) -> URL {
        guard XiaohongshuNoteLink.isNoteSource(sourceURL), isImageHost(imageURL.host) else { return sourceURL }
        // The image CDN refuses the share-shortener origin.
        return URL(string: "https://www.xiaohongshu.com/")!
    }

    private static func isImageHost(_ host: String?) -> Bool {
        host?.lowercased().hasSuffix(".xhscdn.com") == true
    }

    private static func imageURL(_ value: String) -> URL? {
        guard var address = URLComponents(string: value),
              isImageHost(address.host),
              address.user == nil, address.password == nil, address.port == nil else { return nil }
        if address.scheme?.lowercased() == "http" { address.scheme = "https" }
        guard address.scheme?.lowercased() == "https" else { return nil }
        return address.url
    }
}
