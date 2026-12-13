import Foundation

public enum DouyinVideoLink {
    public static func parse(_ shareText: String) -> URL? {
        let pattern = #"https?://[^\s<>"，。；！、【】（）「」]+"#
        let text = shareText.replacingOccurrences(of: #"\://"#, with: "://")
            .replacingOccurrences(of: #"\&"#, with: "&")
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
        guard isPageURL(url) else { return nil }
        var parts = url.path.split(separator: "/")
        let videoID: String?
        if parts.count == 2, parts[0] == "user" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let modalIDs = items.filter { $0.name == "modal_id" }
            guard modalIDs.count == 1 else { return nil }
            videoID = modalIDs[0].value
        } else {
            if parts.first == "share" { parts.removeFirst() }
            guard parts.count == 2, parts[0] == "video" else { return nil }
            videoID = String(parts[1])
        }
        guard let videoID, videoID.range(of: #"\A[0-9]{8,24}\z"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://www.douyin.com/video/\(videoID)")
    }

    public static func workTitle(_ value: String?) -> String? {
        guard let title = value?
            .replacingOccurrences(of: #"\s*[-|｜]\s*抖音\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let genericTitles = ["", "抖音", "抖音视频", "抖音视频播放器", "视频播放器", "抖音精选",
                             "抖音-记录美好生活", "抖音 - 记录美好生活"]
        guard !genericTitles.contains(title) else { return nil }
        let headline = title.replacingOccurrences(of: #"(?:\s+#[^\s#]+)+$"#, with: "", options: .regularExpression)
        return headline.isEmpty ? title : headline
    }

    public static func isPublicVideoURL(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return false }
        // The official embedded player also serves public video from this specific CDN host.
        if host == "v5-dy-ov-experiment.zjcdn.com" { return true }
        let domains = ["douyinvod.com", "douyin.com", "bytecdn.cn", "bytecdn.com", "amemv.com", "snssdk.com"]
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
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
    public let hasTimecode: Bool
    public let isLocallyAligned: Bool

    public init(seconds: Double, endSeconds: Double, text: String, hasTimecode: Bool = true, isLocallyAligned: Bool = false) {
        self.seconds = seconds
        self.endSeconds = endSeconds
        self.text = text
        self.hasTimecode = hasTimecode
        self.isLocallyAligned = isLocallyAligned
    }

    public var timeLabel: String? {
        hasTimecode ? DouyinVideoNote.timeLabel(seconds) : nil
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

public enum DouyinVideoEntry: Sendable {
    case transcript(DouyinTranscriptSegment)
    case frame(Int)
}

public struct DouyinVideoNote: Sendable {
    public let title: String
    public let sourceURL: URL?
    public let duration: Double
    public let transcript: [DouyinTranscriptSegment]
    public let frames: [DouyinVideoFrame]
    public let speechMode: DouyinSpeechMode
    public let coverJPEG: Data?

    public init(
        title: String, sourceURL: URL?, duration: Double, transcript: [DouyinTranscriptSegment],
        frames: [DouyinVideoFrame], speechMode: DouyinSpeechMode = .mandarin, coverJPEG: Data? = nil
    ) {
        self.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
        self.sourceURL = sourceURL
        self.duration = duration
        self.transcript = transcript
        self.frames = frames
        self.speechMode = speechMode
        self.coverJPEG = coverJPEG
    }

    public func withTitle(_ title: String) -> Self {
        .init(
            title: title, sourceURL: sourceURL, duration: duration, transcript: transcript,
            frames: frames, speechMode: speechMode, coverJPEG: coverJPEG
        )
    }

    public static func paragraphs(from segments: [DouyinTranscriptSegment], english: Bool = false) -> [DouyinTranscriptSegment] {
        var paragraphs: [DouyinTranscriptSegment] = []
        var start: Double?
        var end = 0.0
        var sentence = ""
        var reachedSentenceEnd = false
        let endMarks = "。！？!?"
        let closingMarks = "”’」』）】"
        let fullStop: Character = english ? "." : "。"

        func finish(addFullStop: Bool) {
            var text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            if let start, let last = text.last {
                if addFullStop, !last.isPunctuation { text.append(fullStop) }
                paragraphs.append(.init(seconds: start, endSeconds: end, text: text))
            }
            start = nil
            sentence = ""
            reachedSentenceEnd = false
        }

        for segment in segments {
            if start != nil, segment.seconds - end >= 2.5 { finish(addFullStop: true) }
            for character in segment.text {
                if reachedSentenceEnd, !character.isWhitespace,
                   !endMarks.contains(character), !closingMarks.contains(character) {
                    finish(addFullStop: false)
                }
                if english, character.isUppercase, Self.endsEnglishSentence(sentence) {
                    finish(addFullStop: false)
                }
                if start == nil {
                    guard !character.isWhitespace else { continue }
                    start = segment.seconds
                    end = segment.seconds
                }
                sentence.append(character)
                end = max(end, segment.endSeconds)
                reachedSentenceEnd = reachedSentenceEnd || endMarks.contains(character)
                if "，；".contains(character), sentence.count >= 140 { finish(addFullStop: false) }
            }
        }
        finish(addFullStop: true)
        return paragraphs
    }

    static func readingParagraphs(from sentences: [DouyinTranscriptSegment]) -> [DouyinTranscriptSegment] {
        guard var paragraph = sentences.first else { return [] }
        var paragraphs: [DouyinTranscriptSegment] = []
        for sentence in sentences.dropFirst() {
            if startsNewReadingParagraph(after: paragraph.text, before: sentence.text) {
                paragraphs.append(paragraph)
                paragraph = sentence
            } else {
                let separator = readingSeparator(after: paragraph.text, before: sentence.text)
                paragraph = .init(
                    seconds: paragraph.seconds, endSeconds: max(paragraph.endSeconds, sentence.endSeconds),
                    text: paragraph.text + separator + sentence.text, hasTimecode: paragraph.hasTimecode
                )
            }
        }
        paragraphs.append(paragraph)
        return paragraphs
    }

    private static func startsNewReadingParagraph(after paragraph: String, before sentence: String) -> Bool {
        // Keep the opening and continuation of a thought together, even across a long audio pause.
        let tail = paragraph.reversed().drop(while: { #"”’」』）】"')]"#.contains($0) })
        guard let last = tail.first, "。！？.!?".contains(last) else { return false }

        let length = paragraph.count
        let topicOpening = #"^(?:第[一二三四五六七八九十0-9]+(?:个|类|点|步|部分|项)|首先|其次|具体来说|后来|另外|最后|总的来说|总之|接下来|说了这么多|那(?:么|怎么|和)|除了[^。！？]{1,24}(?:还|也)|(?:first|second|third|next|finally|in summary|to sum up|on the other hand)\b)"#
        let changesTopic = length >= 64 && sentence.range(of: topicOpening, options: [.regularExpression, .caseInsensitive]) != nil
        // For prose without a clear transition, prefer another paragraph at a complete sentence.
        return changesTopic || (length >= 95 && length + sentence.count > 190)
    }

    private static func readingSeparator(after paragraph: String, before sentence: String) -> String {
        guard let last = paragraph.last, let first = sentence.first,
              last.isASCII, first.isASCII, first.isLetter || first.isNumber,
              last.isLetter || last.isNumber || #".,:;!?"')]"#.contains(last) else { return "" }
        return " "
    }

    private static func endsEnglishSentence(_ sentence: String) -> Bool {
        guard sentence.last?.isWhitespace == true else { return false }
        let tail = sentence.reversed().drop(while: \.isWhitespace).drop(while: { "\"”’)]".contains($0) })
        guard tail.first == "." else { return false }
        let word = String(tail.dropFirst().prefix(while: { $0.isLetter || $0 == "." }).reversed()).lowercased()
        let abbreviations = ["mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs"]
        return word.count != 1 && !word.contains(".") && !abbreviations.contains(word)
    }

    public static func timeLabel(_ seconds: Double) -> String {
        let value = Int(min(max(0, seconds.isFinite ? seconds : 0), Double(Int32.max)))
        let minutes = value / 60
        if minutes >= 60 {
            return String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, value % 60)
        }
        return String(format: "%02d:%02d", minutes, value % 60)
    }

    public var timeline: [DouyinVideoEntry] {
        let lines: [(Double, DouyinVideoEntry)] = transcript.map { ($0.seconds, .transcript($0)) }
        let pictures: [(Double, DouyinVideoEntry)] = frames.enumerated().map { ($0.element.seconds, .frame($0.offset)) }
        // Swift sorting is stable, so a paragraph comes before a frame at the same time.
        return (lines + pictures).sorted { $0.0 < $1.0 }.map(\.1)
    }

    private var durationLabel: String { frames.isEmpty ? "音频时长" : "视频时长" }

    public var previewDetails: String {
        let time = Self.timeLabel(duration.rounded())
        guard !frames.isEmpty else { return time }
        return "\(time) · \(frames.count) 张截图"
    }

    func notionBlocks(uploadIDs: [UUID]? = nil, coverUploadID: UUID? = nil) -> [NotionPageBlock] {
        var header: [NotionPageBlock] = []
        if coverJPEG != nil {
            header.append(.notionHostedImage(uploadID: coverUploadID, caption: "抖音原视频封面"))
        }
        if let sourceURL { header.append(.link(text: "观看抖音原视频", externalURL: sourceURL)) }
        header += [
            .paragraph("\(durationLabel) \(Self.timeLabel(duration)) · \(speechMode.noteLabel)"),
            .heading(level: 2, text: "完整转录")
        ]
        return header + timeline.flatMap { entry -> [NotionPageBlock] in
            switch entry {
            case let .frame(index):
                return [.notionHostedImage(uploadID: uploadIDs?[index], caption: frames[index].caption)]
            case let .transcript(segment):
                var text = segment.timeLabel.map { "[\($0)] \(segment.text)" } ?? segment.text
                var chunks: [NotionPageBlock] = []
                while !text.isEmpty {
                    let chunk = text.prefix(900)
                    chunks.append(.paragraph(String(chunk)))
                    text.removeFirst(chunk.count)
                }
                return chunks
            }
        }
    }

}

private extension String {
    func ranges(of pattern: String) -> [Range<String.Index>] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        return expression.matches(in: self, range: NSRange(startIndex..., in: self))
            .compactMap { Range($0.range, in: self) }
    }
}
