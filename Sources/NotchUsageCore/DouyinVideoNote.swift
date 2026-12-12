import Foundation

public enum DouyinVideoLink {
    public static func parse(_ shareText: String) -> URL? {
        let pattern = #"https?://[^\s<>"，。；！、【】（）「」]+"#
        let text = shareText.replacingOccurrences(of: #"\://"#, with: "://")
        for match in text.ranges(of: pattern) {
            let value = text[match].trimmingCharacters(in: CharacterSet(charactersIn: ".,;!)]}"))
            guard let url = URL(string: value) else { continue }
            if let canonical = canonical(url) { return canonical }
            guard isPageURL(url), url.host?.lowercased() == "v.douyin.com",
                  url.path.range(of: #"^/[A-Za-z0-9_-]+/?$"#, options: .regularExpression) != nil else { continue }
            let code = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return URL(string: "https://v.douyin.com/\(code)/")
        }
        return nil
    }

    public static func canonical(_ url: URL) -> URL? {
        var parts = url.path.split(separator: "/")
        if parts.first == "share" { parts.removeFirst() }
        guard isPageURL(url), parts.count == 2, parts[0] == "video",
              parts[1].range(of: #"^[0-9]{8,24}$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://www.douyin.com/video/\(parts[1])")
    }

    public static func isPageURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), url.user == nil, url.password == nil, url.port == nil,
              ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return false }
        return ["douyin.com", "www.douyin.com", "v.douyin.com", "open.douyin.com",
                "m.douyin.com", "iesdouyin.com", "www.iesdouyin.com"].contains(host)
    }
}

public struct DouyinTranscriptSegment: Equatable, Sendable {
    public let seconds: Double
    public let endSeconds: Double
    public let text: String

    public init(seconds: Double, endSeconds: Double, text: String) {
        self.seconds = seconds
        self.endSeconds = endSeconds
        self.text = text
    }
}

public struct DouyinVideoFrame: Sendable {
    public let seconds: Double
    public let jpeg: Data

    public init(seconds: Double, jpeg: Data) {
        self.seconds = seconds
        self.jpeg = jpeg
    }

    public var caption: String { "视频画面 · \(DouyinVideoNote.timeLabel(seconds))" }
}

public struct DouyinVideoNote: Sendable {
    public let title: String
    public let sourceURL: URL
    public let duration: Double
    public let transcript: [DouyinTranscriptSegment]
    public let frames: [DouyinVideoFrame]

    public init(title: String, sourceURL: URL, duration: Double, transcript: [DouyinTranscriptSegment], frames: [DouyinVideoFrame]) {
        self.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
        self.sourceURL = sourceURL
        self.duration = duration
        self.transcript = transcript
        self.frames = frames
    }

    public static func paragraphs(from segments: [DouyinTranscriptSegment]) -> [DouyinTranscriptSegment] {
        var paragraphs: [DouyinTranscriptSegment] = []
        for segment in segments where !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let previous = paragraphs.last,
               segment.seconds - previous.endSeconds < 2.5,
               previous.endSeconds - previous.seconds < 25,
               previous.text.count + segment.text.count <= 300 {
                paragraphs[paragraphs.count - 1] = .init(
                    seconds: previous.seconds, endSeconds: segment.endSeconds, text: previous.text + segment.text
                )
            } else {
                paragraphs.append(segment)
            }
        }
        return paragraphs
    }

    public static func timeLabel(_ seconds: Double) -> String {
        let value = Int(min(max(0, seconds.isFinite ? seconds : 0), Double(Int32.max)))
        let minutes = value / 60
        if minutes >= 60 {
            return String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, value % 60)
        }
        return String(format: "%02d:%02d", minutes, value % 60)
    }

    var textBlocks: [NotionPageBlock] {
        [
            .link(text: "观看抖音原视频", externalURL: sourceURL),
            .paragraph("视频时长 \(Self.timeLabel(duration)) · 本机自动语音转录"),
            .heading(level: 2, text: "完整转录")
        ] + transcript.flatMap { segment -> [NotionPageBlock] in
            var text = "[\(Self.timeLabel(segment.seconds))] \(segment.text)"
            var chunks: [NotionPageBlock] = []
            while !text.isEmpty {
                let chunk = text.prefix(900)
                chunks.append(.paragraph(String(chunk)))
                text.removeFirst(chunk.count)
            }
            return chunks
        } + [.heading(level: 2, text: "关键画面")]
    }
}

private extension String {
    func ranges(of pattern: String) -> [Range<String.Index>] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: self, range: NSRange(startIndex..., in: self))
            .compactMap { Range($0.range, in: self) }
    }
}
