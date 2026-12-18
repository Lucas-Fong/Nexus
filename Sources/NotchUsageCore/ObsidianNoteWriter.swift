import Darwin
import Foundation

public struct ObsidianNoteWriter: Sendable {
    public struct Document: Sendable {
        public let fileURL: URL

        /// Use the full path so two vaults with the same name cannot be confused.
        public var openURL: URL? {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            guard let path = fileURL.path.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            return URL(string: "obsidian://open?path=\(path)&paneType=tab")
        }
    }

    private let store: FileObsidianCollectionStore

    public init(store: FileObsidianCollectionStore) {
        self.store = store
    }

    public func create(
        _ action: NotionQuickActionShortcutTarget, configuration: ObsidianCollectionConfiguration,
        calendarContext: NotionCalendarPageContext? = nil, date: Date = Date(), timeZone: TimeZone = .current
    ) async throws -> Document {
        let folder = configuration.folder(for: action)
        func checkDestination() throws {
            try Task.checkCancellation()
            guard let current = try store.load(), current.vaultPath == configuration.vaultPath,
                  current.folder(for: action) == folder else {
                throw ObsidianCollectionError.configurationChanged
            }
        }
        try checkDestination()
        let directory = try configuration.openDirectory(folder: folder, create: true)
        defer { close(directory) }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let timestamp = formatter.string(from: date)
        let prefix = action == .note ? "笔记" : "会议纪要"
        let name = calendarContext?.title ?? timestamp.replacingOccurrences(of: ":", with: ".")
        let title = "\(prefix) · \(name)"
        let body = Self.body(action, context: calendarContext, timestamp: timestamp)
        try checkDestination()
        let file = try ObsidianFileWriter.publish(Data(body.utf8), title: title, in: directory)
        let root = URL(fileURLWithPath: configuration.vaultPath, isDirectory: true)
        let parent = folder.isEmpty ? root : root.appendingPathComponent(folder, isDirectory: true)
        return Document(fileURL: parent.appendingPathComponent(file))
    }

    private static func body(
        _ action: NotionQuickActionShortcutTarget, context: NotionCalendarPageContext?, timestamp: String
    ) -> String {
        var lines: [String] = []
        if let context {
            lines.append("# " + ObsidianMarkdown.escape(context.title))
            lines.append("")
            for block in context.blocks {
                switch block {
                case let .heading(_, text): lines.append("## " + ObsidianMarkdown.escape(text))
                case let .paragraph(text):
                    lines += ["", ObsidianMarkdown.escape(text)]
                case let .listItem(text): lines.append("- " + ObsidianMarkdown.escape(text))
                case let .richText(kind, runs):
                    // A paragraph directly following a list is part of its last item in Markdown.
                    if kind == .paragraph { lines.append("") }
                    lines.append(ObsidianMarkdown.richText(kind, runs))
                default: break
                }
            }
            lines.append("")
        }
        switch action {
        case .meetingRecord:
            if context == nil {
                lines += ["- 时间：\(timestamp)", "- 参会人：", ""]
            }
            lines += ["## 讨论要点", "", "", "## 会议结论", "", "", "## 待办事项", "", "- [ ] ", ""]
        case .note:
            // Open a blank editor for ordinary notes. Calendar notes start below the event details.
            if context != nil { lines += ["## 笔记", "", ""] }
        }
        return lines.joined(separator: "\n")
    }
}
