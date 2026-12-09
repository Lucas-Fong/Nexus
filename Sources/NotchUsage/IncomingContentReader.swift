import AppKit
import UniformTypeIdentifiers
import NotchUsageCore

enum IncomingContent: Equatable, Sendable {
    case httpsURL(URL)
    case invalidURL
    case text(String)
    case images([Data])
    case invalidImage
}

@MainActor
enum IncomingContentReader {
    private static let imagePasteboardTypes: [NSPasteboard.PasteboardType] = [
        .tiff,
        NSPasteboard.PasteboardType("public.png"),
        NSPasteboard.PasteboardType("public.jpeg"),
        NSPasteboard.PasteboardType("public.heic"),
        NSPasteboard.PasteboardType("org.webmproject.webp")
    ]

    static let registeredPasteboardTypes: [NSPasteboard.PasteboardType] =
        [.URL, .fileURL, .string] + imagePasteboardTypes

    static func read(from info: NSDraggingInfo) -> IncomingContent? {
        read(from: info.draggingPasteboard)
    }

    static func read(from pasteboard: NSPasteboard) -> IncomingContent? {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        if !urls.isEmpty {
            if urls.count == 1, let url = urls.first {
                return content(for: url)
            }
            if urls.allSatisfy({ $0.isFileURL && isImageFile($0) }) {
                return imageFiles(from: urls)
            }
            return .invalidURL
        }

        let text = pasteboard.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let text, !text.isEmpty, let urlContent = explicitURLContent(in: text) {
            return urlContent
        }

        if let imageData = imageData(from: pasteboard) {
            return imageData.isEmpty ? .invalidImage : .images(imageData)
        }

        guard let text, !text.isEmpty else {
            return nil
        }
        return .text(text)
    }

    private static func content(for url: URL, originalText: String? = nil) -> IncomingContent {
        if let sourceURL = CollectionURLValidation.webCollectionInputURL(originalText ?? url.absoluteString) {
            return .httpsURL(sourceURL)
        }
        if url.isFileURL {
            return isImageFile(url) ? imageFiles(from: [url]) : .invalidURL
        }
        return .invalidURL
    }

    private static func imageFiles(from urls: [URL]) -> IncomingContent {
        let imageData = urls.compactMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
        guard imageData.count == urls.count, !imageData.isEmpty else { return .invalidImage }
        return .images(imageData)
    }

    private static func imageData(from pasteboard: NSPasteboard) -> [Data]? {
        let items = pasteboard.pasteboardItems ?? []
        var imageData: [Data] = []
        var advertisedImageCount = 0
        for item in items {
            guard let type = item.availableType(from: imagePasteboardTypes) else { continue }
            guard let data = item.data(forType: type) else { return [] }
            advertisedImageCount += 1
            imageData.append(data)
        }
        if advertisedImageCount > 0 { return imageData }

        let imageObjects = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage] ?? []
        guard !imageObjects.isEmpty else {
            let advertisesImage = items.contains { item in
                item.availableType(from: imagePasteboardTypes) != nil
            }
            return advertisesImage ? [] : nil
        }
        let representations = imageObjects.compactMap(\.tiffRepresentation)
        return representations.count == imageObjects.count ? representations : []
    }

    private static func isImageFile(_ url: URL) -> Bool {
        guard url.isFileURL,
              let type = UTType(filenameExtension: url.pathExtension) else {
            return false
        }
        return type.conforms(to: .image)
    }

    private static func explicitURLContent(in text: String) -> IncomingContent? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let rawScheme = String(text[..<colon])
        guard let first = rawScheme.unicodeScalars.first,
              CharacterSet.letters.contains(first),
              rawScheme.unicodeScalars.dropFirst().allSatisfy({
                  CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+.-")).contains($0)
              }) else {
            return nil
        }

        let scheme = rawScheme.lowercased()
        let remainder = text[text.index(after: colon)...]
        let knownNonHierarchicalSchemes: Set<String> = ["http", "https", "file", "mailto", "ftp", "tel", "data"]
        let hasCompactURIPath = !remainder.isEmpty && !remainder.contains(where: { $0.isWhitespace })
        guard remainder.hasPrefix("//") || hasCompactURIPath || knownNonHierarchicalSchemes.contains(scheme) else {
            return nil
        }
        guard let url = URL(string: text) else { return .invalidURL }
        return content(for: url, originalText: text)
    }
}
