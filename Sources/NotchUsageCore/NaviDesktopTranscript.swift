import Foundation

public struct NaviDesktopNode: Sendable {
    public let role: String
    public let text: String
    public let children: [Self]

    public init(role: String, text: String = "", children: [Self] = []) {
        self.role = role
        self.text = text
        self.children = children
    }

    var isUserMarker: Bool { role == "AXButton" && text == "复制用户消息" }

    var readableText: String {
        guard role != "AXButton" && role != "AXTextArea" else { return "" }
        if children.isEmpty { return text }
        return children.map(\.readableText).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    fileprivate var replyContent: String {
        switch role {
        case "AXButton", "AXTextArea":
            return ""
        case "AXLineBreak":
            return "\n"
        case "AXListMarker":
            return text.last?.isWhitespace == false ? text + " " : text
        default:
            if children.isEmpty { return text }
        }

        // WebKit exposes styled runs within a paragraph as neighboring inline nodes.
        let separator = children.allSatisfy(\.isInlineReplyNode) ? "" : "\n"
        return children.map(\.replyContent).filter { !$0.isEmpty }.joined(separator: separator)
    }

    private var isInlineReplyNode: Bool {
        switch role {
        case "AXStaticText", "AXLink", "AXImage", "AXLineBreak", "AXListMarker": true
        default: false
        }
    }
}

public struct NaviDesktopTranscript: Equatable, Sendable {
    public struct Anchor: Equatable, Sendable {
        private let prompts: [String]
        private let firstReply: String?

        public var count: Int { prompts.count }

        public init(prompt: String) {
            self.init(prompts: [Self.normalized(prompt)], firstReply: nil)
        }

        fileprivate init(prompts: [String], firstReply: String?) {
            self.prompts = prompts
            self.firstReply = firstReply
        }

        public func appending(prompt: String) -> Self {
            Self(prompts: prompts + [Self.normalized(prompt)], firstReply: firstReply)
        }

        public func matches(_ transcript: NaviDesktopTranscript, allowingFollowUps: Bool = false) -> Bool {
            guard transcript.turns.count == count ||
                    (allowingFollowUps && transcript.turns.count > count) else { return false }
            guard zip(prompts, transcript.turns).allSatisfy({ $0 == Self.normalized($1.prompt) }) else { return false }
            guard let firstReply, let observed = transcript.turns.first?.reply else { return true }
            return firstReply == Self.normalized(observed)
        }

        fileprivate static func normalized(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }

    public struct Turn: Equatable, Sendable {
        public let prompt: String
        public let reply: String
        public var wasStopped: Bool { reply == "已停止本轮处理。" }
    }

    public let turns: [Turn]
    public let isGenerating: Bool
    public let activity: String?

    public var anchor: Anchor? {
        guard let first = turns.first else { return nil }
        let finishedFirst = turns.count > 1 || !isGenerating
        let firstReply = finishedFirst && !first.reply.isEmpty ? Anchor.normalized(first.reply) : nil
        return Anchor(prompts: turns.map { Anchor.normalized($0.prompt) }, firstReply: firstReply)
    }

    public func matches(turnCount: Int, latestPrompt: String) -> Bool {
        guard turns.count == turnCount, let last = turns.last else { return false }
        return last.prompt.split(whereSeparator: \.isWhitespace) == latestPrompt.split(whereSeparator: \.isWhitespace)
    }

    public static func parse(_ controls: [NaviDesktopNode]) -> Self {
        let nodes = controls.flatMap { expandTurnWrapper($0) }
        let markers = nodes.indices.filter { nodes[$0].isUserMarker }
        let turns = markers.enumerated().compactMap { offset, marker -> Turn? in
            guard marker >= 2 else { return nil }
            let prompt = nodes[marker - 2].readableText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty else { return nil }
            let nextMarker = offset + 1 < markers.count ? markers[offset + 1] : nodes.endIndex
            let answer = nodes[(marker + 1)..<nextMarker].lazy.compactMap(replyText).first ?? ""
            return Turn(prompt: prompt, reply: answer)
        }
        let generating = nodes.contains { $0.role == "AXButton" && isStopLabel($0.text) }
        let latest = nodes[(markers.last.map { $0 + 1 } ?? nodes.startIndex)...]
        let activity = generating
            ? latest.last { $0.role == "AXButton" && $0.text.hasPrefix("Navi 正在") }?.text
            : nil
        return .init(turns: turns, isGenerating: generating, activity: activity)
    }

    public static func isComposerHint(_ text: String) -> Bool {
        let hint = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return hint == "说事、贴原话、拖文件都行；输入 / 可调用 Skill；输入@可引用材料"
            || hint == "继续补充内容，或输入 / 调用 Skill…"
    }

    public static func isStopLabel(_ label: String) -> Bool {
        label.hasPrefix("停止本轮整理") || label == "停止生成" || label == "停止回复"
    }

    private static func expandTurnWrapper(_ node: NaviDesktopNode) -> [NaviDesktopNode] {
        if let marker = node.children.firstIndex(where: \.isUserMarker), marker >= 2,
           let prompt = node.children[..<(marker - 1)].last(where: {
               $0.role == "AXGroup" && !$0.readableText.isEmpty
           }) {
            // Navi puts file names and sizes between the prompt group and the timestamp.
            return [prompt, node.children[marker - 1], node.children[marker]]
                + node.children.dropFirst(marker + 1).flatMap(expandTurnWrapper)
        }
        let containsUserMarker = node.children.contains { child in
            child.isUserMarker || child.children.contains(where: \.isUserMarker)
        }
        return containsUserMarker ? node.children.flatMap(expandTurnWrapper) : [node]
    }

    private static func replyText(_ node: NaviDesktopNode) -> String? {
        guard node.role != "AXButton" else { return nil }
        if let nested = node.children.lazy.compactMap(replyText).first { return nested }
        let body = node.children.prefix { child in
            child.role != "AXButton" || (child.text != "分享链接" && child.text != "复制 Markdown")
        }
        let parts = body.map(\.replyContent).filter { !$0.isEmpty }
        let text = (node.children.isEmpty ? node.text : parts.joined(separator: "\n"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("Navi ") || text.hasPrefix("Navi\n") else { return nil }
        return String(text.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
