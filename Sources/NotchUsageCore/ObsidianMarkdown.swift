import Foundation

enum ObsidianMarkdown {
    static func fileStem(_ title: String, fallback: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|#[]^").union(.controlCharacters)
        let clean = title.components(separatedBy: forbidden).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var result = ""
        for character in clean {
            guard result.utf8.count + character.utf8.count <= 180 else { break }
            result.append(character)
        }
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return result.isEmpty ? fallback : result
    }

    static func render(_ article: WebArticle, attachments: [URL: String], date: Date) throws -> Data {
        let metadata = article.metadata
        let properties: [(String, String?)] = [
            ("title", metadata.title), ("source", metadata.sourceURL.absoluteString),
            ("site", metadata.siteName ?? metadata.sourceURL.host), ("author", metadata.author),
            ("published", metadata.publishedAt), ("clipped", date.ISO8601Format()),
            ("description", metadata.summary), ("cover", metadata.coverURL?.absoluteString)
        ]
        // JSON strings are valid double-quoted YAML scalars, including quotes and newlines.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        var lines = ["---"]
        for (key, value) in properties {
            guard let value else { continue }
            lines.append("\(key): " + String(decoding: try encoder.encode(value), as: UTF8.self))
        }
        lines.append("---")
        var blocks = [lines.joined(separator: "\n"), "# " + escape(metadata.title),
                      "[阅读原文](<\(metadata.sourceURL.absoluteString)>)"]
        for (index, node) in article.nodes.enumerated() {
            switch node {
            case let .heading(level, text):
                if index == 0, text == metadata.title { continue }
                blocks.append(block(.heading(level: level), escape(text)))
            case let .paragraph(text): blocks.append(escape(text))
            case let .listItem(text): blocks.append(block(.listItem, escape(text)))
            case let .quote(text): blocks.append(block(.quote, escape(text)))
            case let .richText(kind, runs):
                blocks.append(richText(kind, runs))
            case let .code(language, text):
                let run = text.split(whereSeparator: { $0 != "~" }).map(\.count).max() ?? 0
                let fence = String(repeating: "~", count: max(3, run + 1))
                // Unknown language hints can invoke Obsidian plugin renderers.
                let hint = language.flatMap { codeLanguages.contains($0.lowercased()) ? $0 : nil } ?? ""
                blocks.append("\(fence)\(hint)\n\(text)\n\(fence)")
            case let .image(url, alt):
                let target = attachments[url] ?? url.absoluteString
                blocks.append("![\(escape(alt ?? ""))](<\(target)>)")
            case let .canvasPage(asset):
                guard let path = attachments[asset.fileURL] else { throw ObsidianCollectionError.cannotWrite }
                blocks.append("![第 \(asset.pageNumber) 页](<\(path)>)")
            case let .video(url, title):
                blocks.append("[\(escape(title ?? "查看视频"))](<\(url.absoluteString)>)")
            }
        }
        return Data((blocks.joined(separator: "\n\n") + "\n").utf8)
    }

    private static let codeLanguages: Set<String> = [
        "bash", "c", "c++", "cpp", "cs", "csharp", "css", "dart", "diff", "go", "html", "java", "javascript",
        "js", "json", "jsx", "kotlin", "lua", "markdown", "php", "python", "r", "ruby", "rust", "scala", "sh",
        "shell", "sql", "swift", "text", "toml", "ts", "tsx", "typescript", "xml", "yaml", "zsh"
    ]

    static func richText(_ kind: WebArticleRichTextBlockKind, _ runs: [WebArticleTextRun]) -> String {
        let content = runs.map { run in
            let text = escape(run.text)
            guard let url = run.linkURL, url.scheme?.lowercased() == "https" else { return text }
            return "[\(text)](<\(url.absoluteString)>)"
        }.joined()
        return block(kind, content)
    }

    private static func block(_ kind: WebArticleRichTextBlockKind, _ text: String) -> String {
        switch kind {
        case let .heading(level): String(repeating: "#", count: level + 1) + " " + text
        case .paragraph: text
        case .listItem: "- " + text.replacingOccurrences(of: "\n", with: "\n  ")
        case .quote: "> " + text.replacingOccurrences(of: "\n", with: "\n> ")
        }
    }

    /// Captured text is plain text, not markup supplied by the page. In particular
    /// it must not create Obsidian embeds, HTML elements or fenced plugin blocks.
    static func escape(_ text: String) -> String {
        var output = ""
        var lineStart = true
        for character in text {
            if "\\[]*_\u{60}<>~#|$".contains(character) || (lineStart && "-+=".contains(character)) {
                output.append("\\")
            }
            output.append(character)
            lineStart = character.isNewline
        }
        return output
    }
}
