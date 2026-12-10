import Foundation

public struct QuickCaptureNote: Sendable {
    public static let maximumLength = 5_000

    public let text: String
    public let title: String

    public init(_ draft: String) throws {
        let text = draft.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ValidationError.empty }
        guard text.utf16.count <= Self.maximumLength else { throw ValidationError.tooLong }
        self.text = text
        title = String(trimmed.prefix(while: { !$0.isNewline }).prefix(80))
            .trimmingCharacters(in: .whitespaces)
    }

    public enum ValidationError: Error {
        case empty
        case tooLong
    }

    // Keep the original line breaks and keep each text run within both APIs' limits.
    var bodyBlock: NotionPageBlock {
        var runs: [WebArticleTextRun] = []
        var part = ""
        var length = 0
        for scalar in text.unicodeScalars {
            let scalarLength = scalar.value < 0x10000 ? 1 : 2
            if length + scalarLength > 1_500 {
                runs.append(.init(text: part))
                part = ""
                length = 0
            }
            part.unicodeScalars.append(scalar)
            length += scalarLength
        }
        if !part.isEmpty { runs.append(.init(text: part)) }
        return .richText(kind: .paragraph, runs: runs)
    }
}
