import Foundation

public struct NotionCalendarPageContext: Sendable {
    public let title: String
    let blocks: [NotionPageBlock]

    public init(event: WorkspaceCalendarEvent, provider: WorkspaceCalendarProvider, timeZone: TimeZone = .current) {
        title = event.title
        let details = WorkspaceCalendarEventDetails(event: event)
        var blocks: [NotionPageBlock] = [
            .heading(level: 3, text: "日程信息"),
            .listItem("时间：\(Self.timeRange(for: event, timeZone: timeZone))"),
            .listItem("日历：\(event.calendarName ?? provider.title)")
        ]
        if let location = details.location {
            blocks.append(.listItem("地点：\(location)"))
        }
        if !event.attendees.isEmpty {
            let list = WebArticleTextRun(text: "参会人：\(event.attendees.joined(separator: "、"))")
            blocks.append(contentsOf: WebArticle.richTextChunks([list], maximumCharacters: 1_800).map {
                .richText(kind: .listItem, runs: $0)
            })
        }
        if let number = details.meetingNumber, details.notes?.filter(\.isNumber).contains(number) != true {
            blocks.append(.listItem("会议号：\(number)"))
        }
        if let link = details.meetingURL {
            blocks.append(.richText(kind: .listItem, runs: [
                .init(text: "入会链接："), .init(text: "打开会议邀请", linkURL: link)
            ]))
        }
        if let notes = details.notes {
            let linked = details.linkedText(notes, meetingDestination: details.meetingURL)
            let runs = [WebArticleTextRun(text: "备注：")] + linked.runs.map { run in
                WebArticleTextRun(text: String(linked[run.range].characters), linkURL: run.link)
            }
            blocks.append(contentsOf: WebArticle.richTextChunks(runs, maximumCharacters: 1_800).map {
                .richText(kind: .paragraph, runs: $0)
            })
        }
        self.blocks = blocks
    }

    private static func timeRange(for event: WorkspaceCalendarEvent, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        if event.isAllDay {
            formatter.dateFormat = "yyyy-MM-dd"
            let start = formatter.string(from: event.start)
            let lastDay = max(event.start, event.end.addingTimeInterval(-1))
            if calendar.isDate(event.start, inSameDayAs: lastDay) { return "\(start)（全天）" }
            return "\(start) 至 \(formatter.string(from: lastDay))（全天）"
        }

        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let start = formatter.string(from: event.start)
        if event.end == event.start { return start }
        if calendar.isDate(event.start, inSameDayAs: event.end) { formatter.dateFormat = "HH:mm" }
        return "\(start) – \(formatter.string(from: event.end))"
    }
}
