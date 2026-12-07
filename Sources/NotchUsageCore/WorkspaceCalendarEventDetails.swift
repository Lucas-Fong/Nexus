import Foundation

public struct WorkspaceCalendarEventDetails: Sendable {
    public let location: String?
    public let notes: String?
    public let meetingURL: URL?
    public let attachedURL: URL?
    public let fullInvitation: String?
    public let meetingNumber: String?

    public var nativeMeetingURL: URL? {
        guard let meetingNumber else { return nil }
        var components = URLComponents()
        components.scheme = "wemeet"
        components.host = "page"
        components.path = "/inmeeting"
        components.queryItems = [URLQueryItem(name: "meeting_code", value: meetingNumber)]
        return components.url
    }

    public init(event: WorkspaceCalendarEvent) {
        let isWeComInvitation = [event.location, event.notes].compactMap { $0 }.contains {
            $0.contains("参加企业微信会议")
                || ($0.contains("点击链接入会") && $0.contains("https://work.weixin.qq.com/webapp/tm/"))
        }
        let locationLines = Self.lines(event.location, decodeEscapes: isWeComInvitation)
        let noteLines = Self.lines(event.notes, decodeEscapes: isWeComInvitation)
        let locationLinks = Self.meetingLinks(in: locationLines)
        let notesLinks = Self.meetingLinks(in: noteLines)
        let attachedMeeting = event.url.flatMap { Self.meetingLink($0.absoluteString) }
        let meeting = locationLinks.first?.url ?? notesLinks.first?.url ?? attachedMeeting
        meetingURL = meeting
        attachedURL = event.url == meeting ? nil : event.url
        meetingNumber = Self.meetingNumber(url: meeting, lines: noteLines + locationLines)

        let locationText = Self.text(Self.removing(meeting, in: locationLines, links: locationLinks))
        location = isWeComInvitation
            ? locationText.flatMap { Self.field($0, named: "会议室") ?? $0 }
            : locationText

        let invitationLines = noteLines.filter { !isWeComInvitation || !Self.isSeparator($0) }
        let notesWithoutLinks = Self.removing(meeting, in: noteLines, links: notesLinks)
        let summaryLines = isWeComInvitation
            ? Self.summarizeInvitation(notesWithoutLinks, title: event.title)
            : notesWithoutLinks
        notes = Self.text(summaryLines, compact: isWeComInvitation)
        let invitation = Self.text(invitationLines, compact: isWeComInvitation)
        fullInvitation = isWeComInvitation && invitation != notes ? invitation : nil
    }

    public func linkedText(_ value: String, meetingDestination: URL?) -> AttributedString {
        var text = AttributedString(value)
        let textRange = NSRange(value.startIndex..., in: value)
        for match in Self.linkDetector?.matches(in: value, range: textRange) ?? [] {
            if let url = match.url, url.scheme?.lowercased() == "https",
               let range = Range(match.range, in: value), let linkRange = Range(range, in: text) {
                text[linkRange].link = url
            }
        }
        if let meetingDestination, let meetingNumber {
            for (range, number) in Self.meetingNumbers(in: value) where number == meetingNumber {
                if let linkRange = Range(range, in: text) {
                    text[linkRange].link = meetingDestination
                }
            }
        }
        return text
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let meetingNumberPattern = try? NSRegularExpression(
        pattern: #"(?m)^[ \t]*#?(?:企业微信会议号?|腾讯会议号?|会议号)[ \t]*[：:][ \t]*([0-9]{3}(?:[ \t\-－–]*[0-9]{3}){2})(?![ \t\-－–]*[0-9])"#
    )

    private static func meetingNumbers(in value: String) -> [(Range<String.Index>, String)] {
        let range = NSRange(value.startIndex..., in: value)
        return meetingNumberPattern?.matches(in: value, range: range).compactMap { match in
            guard let number = Range(match.range(at: 1), in: value) else { return nil }
            return (number, String(value[number].filter(\.isNumber)))
        } ?? []
    }

    private static func meetingNumber(url: URL?, lines: [String]) -> String? {
        if let url, let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "mc" })?.value,
           code.utf8.count == 9, code.utf8.allSatisfy({ (48...57).contains($0) }) {
            return code
        }
        let text = lines.joined(separator: "\n")
        guard url != nil || text.contains("企业微信会议") || text.contains("腾讯会议") else { return nil }
        let codes = Set(meetingNumbers(in: text).map(\.1))
        return codes.count == 1 ? codes.first : nil
    }

    private struct MeetingLink {
        let url: URL
        let lines: ClosedRange<Int>
    }

    private static func lines(_ value: String?, decodeEscapes: Bool) -> [String] {
        guard var value else { return [] }
        value = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if decodeEscapes {
            // Some calendar clients leave WeCom's escaped CRLF (or just the CR) in the text.
            value = value.replacingOccurrences(of: #"\\r\\n|\\r(?![A-Za-z0-9_])|\\n(?![A-Za-z0-9_])"#,
                                               with: "\n", options: .regularExpression)
        }
        return value.components(separatedBy: "\n")
    }

    private static func meetingLinks(in lines: [String]) -> [MeetingLink] {
        lines.indices.compactMap { index in
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if let url = meetingLink(line) { return MeetingLink(url: url, lines: index...index) }
            guard let prompt = line.range(of: #"^点击链接入会(?:[，,]\s*或添加至会议列表)?\s*[:：]?\s*"#,
                                          options: .regularExpression) else { return nil }
            let remainder = String(line[prompt.upperBound...])
            if !remainder.isEmpty {
                return meetingLink(remainder).map { MeetingLink(url: $0, lines: index...index) }
            }
            guard let next = lines.indices.dropFirst(index + 1).first(where: {
                !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty
            }), let url = meetingLink(lines[next].trimmingCharacters(in: .whitespaces)) else { return nil }
            return MeetingLink(url: url, lines: index...next)
        }
    }

    private static func meetingLink(_ value: String) -> URL? {
        guard value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: value), url.scheme?.lowercased() == "https", url.user == nil, url.password == nil
        else { return nil }
        switch url.host?.lowercased() {
        case "work.weixin.qq.com" where url.path.hasPrefix("/webapp/tm/") && url.path.count > "/webapp/tm/".count:
            return url
        case "meeting.tencent.com" where url.path.hasPrefix("/dm/") && url.path.count > "/dm/".count:
            return url
        default:
            return nil
        }
    }

    private static func removing(_ url: URL?, in lines: [String], links: [MeetingLink]) -> [String] {
        let linkRows = Set(links.filter { $0.url == url }.flatMap(\.lines))
        return lines.indices.filter { !linkRows.contains($0) }.map { lines[$0] }
    }

    private static func summarizeInvitation(_ lines: [String], title: String) -> [String] {
        let lines = lines.filter { !isSeparator($0) }
        guard let header = lines.firstIndex(where: {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return line.hasSuffix("邀请你参加企业微信会议") || line.hasSuffix("邀请您参加企业微信会议")
        }) else { return lines }

        var duplicateRows: Set<Int> = [header]
        for index in lines.indices.dropFirst(header + 1) {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if let subject = field(line, named: "会议主题") {
                if subject == title { duplicateRows.insert(index) }
            } else if let time = field(line, named: "会议时间") {
                if time.range(of: #"^\d{4}[/\-]\d{1,2}[/\-]\d{1,2}\s+\d{1,2}:\d{2}"#,
                              options: .regularExpression) != nil {
                    duplicateRows.insert(index)
                }
            } else {
                break
            }
        }
        return lines.indices.filter { !duplicateRows.contains($0) }.map { lines[$0] }
    }

    private static func field(_ line: String, named label: String) -> String? {
        guard line.hasPrefix(label) else { return nil }
        let suffix = line.dropFirst(label.count).drop(while: \.isWhitespace)
        guard suffix.first == "：" || suffix.first == ":" else { return nil }
        let value = suffix.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func isSeparator(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        return line.count >= 8 && line.allSatisfy { $0 == "." || $0 == "·" || $0 == "…" || $0 == "-" }
    }

    private static func text(_ lines: [String], compact: Bool = false) -> String? {
        var value = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if compact {
            value = value.replacingOccurrences(of: #"\n(?:[^\S\n]*\n){2,}"#, with: "\n\n", options: .regularExpression)
        }
        return value.isEmpty ? nil : value
    }
}
