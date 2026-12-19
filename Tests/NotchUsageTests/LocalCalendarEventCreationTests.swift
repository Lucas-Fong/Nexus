import Foundation
import NotchUsageCore

@MainActor
enum LocalCalendarEventCreationTests {
    private static let work = LocalCalendarSource(id: "work", calendarTitle: "工作", accountTitle: "企业微信",
                                                   allowsContentModifications: true)
    private static let other = LocalCalendarSource(id: "other", calendarTitle: "工作", accountTitle: "个人",
                                                    allowsContentModifications: true)
    private static let readOnly = LocalCalendarSource(id: "shared", calendarTitle: "共享", accountTitle: "",
                                                       allowsContentModifications: false)

    private static func targets(
        _ ids: Set<String> = ["work", "shared"], enabled: Bool = true, authorized: Bool = true
    ) -> LocalCalendarDestinations {
        LocalCalendarDestinations(sourceEnabled: enabled, hasFullAccess: authorized, selectedIDs: ids,
                                  sources: [work, other, readOnly])
    }

    private static func expectRejected(
        _ draft: LocalCalendarEventDraft, by destinations: LocalCalendarDestinations,
        with expected: LocalCalendarCreationError
    ) throws {
        TestCase.expectEqual(draft.validationIssue(in: destinations), expected)
        var calls = 0
        var rejection: LocalCalendarCreationError?
        do {
            try draft.submit(to: destinations, write: { _, _ in calls += 1 }, refresh: { calls += 1 })
        } catch let error as LocalCalendarCreationError {
            rejection = error
        }
        TestCase.expectEqual(rejection, expected)
        TestCase.expectEqual(calls, 0)
        TestCase.expectEqual(draft.state, .editing)
    }

    static func run() {
        TestCase.run("添加日程只列出已选可写日历，按账户区分同名日历") {
            let display = CalendarSelection(items: [work, other, readOnly].map(\.selectionItem),
                                            selectedIDs: ["work", "shared"])
            TestCase.expectEqual(display.selected.map(\.id), ["work", "shared"])
            TestCase.expectEqual(display.selected.map(\.isReadOnly), [false, true])
            let single = targets()
            TestCase.expectEqual(single.choices, [work])
            TestCase.expectEqual(single.choices.first?.title, "工作 · 企业微信")
            TestCase.expectEqual(LocalCalendarEventDraft(destinations: single).calendarID, work.id)
            let multiple = targets(["work", "other", "shared"])
            TestCase.expectEqual(multiple.choices.map(\.id), ["work", "other"])
            let draft = LocalCalendarEventDraft(destinations: multiple)
            draft.title = "讨论"
            TestCase.expectNil(draft.calendarID)
            try expectRejected(draft, by: multiple, with: .missingDestination)
            draft.calendarID = "shared"
            try expectRejected(draft, by: multiple, with: .destinationUnavailable)
            draft.calendarID = "other"
            try expectRejected(draft, by: single, with: .destinationUnavailable)
            TestCase.expectEqual(draft.calendarID, "other")
        }

        TestCase.run("保存时重新检查本地来源、完整权限和最新勾选，失效时不改写其他日历") {
            let draft = LocalCalendarEventDraft(destinations: targets())
            draft.title = "保留这份草稿"
            let blocked: [(LocalCalendarDestinations, LocalCalendarCreationError)] = [
                (targets(enabled: false), .sourceDisabled),
                (targets(authorized: false), .accessRequired),
                (targets([]), .noSelection),
                (targets(["shared"]), .noWritableCalendar),
                (targets(["deleted"]), .noWritableCalendar)
            ]
            for (destinations, issue) in blocked {
                TestCase.expectEqual(destinations.choices, [])
                try expectRejected(draft, by: destinations, with: issue)
            }
            let locked = LocalCalendarSource(id: work.id, calendarTitle: work.calendarTitle,
                                             accountTitle: work.accountTitle, allowsContentModifications: false)
            let changed = LocalCalendarDestinations(sourceEnabled: true, hasFullAccess: true,
                                                     selectedIDs: ["work", "other"], sources: [locked, other])
            try expectRejected(draft, by: changed, with: .destinationUnavailable)
            TestCase.expectEqual(draft.calendarID, "work")
            TestCase.expectEqual(draft.title, "保留这份草稿")
        }

        TestCase.run("空白标题、相同或倒序时间及倒序全天日期均不写入") {
            let destinations = targets()
            let draft = LocalCalendarEventDraft(destinations: destinations)
            draft.title = " \n\t"
            try expectRejected(draft, by: destinations, with: .missingTitle)
            draft.title = "讨论"
            draft.end = draft.start
            try expectRejected(draft, by: destinations, with: .invalidTime)
            draft.end = draft.start.addingTimeInterval(-60)
            try expectRejected(draft, by: destinations, with: .invalidTime)
            draft.isAllDay = true
            draft.end = Calendar.current.date(byAdding: .day, value: -1, to: draft.start)!
            try expectRejected(draft, by: destinations, with: .invalidDay)
        }

        TestCase.run("取消已填写的日程后，即使收到迟到的保存操作也不会写入或刷新") {
            let destinations = targets()
            let draft = LocalCalendarEventDraft(destinations: destinations)
            draft.title = "取消创建"
            draft.cancel()
            var calls = 0
            let saved = try draft.submit(to: destinations, write: { _, _ in calls += 1 }, refresh: { calls += 1 })
            TestCase.expectEqual(saved, false)
            TestCase.expectEqual(calls, 0)
            TestCase.expectEqual(draft.state, .cancelled)
        }

        TestCase.run("写入失败保留字段并允许重试，保存期间重入和成功后重复提交均不再写入") {
            enum Failure: Error { case rejected }
            let destinations = targets(["work", "other"])
            let draft = LocalCalendarEventDraft(destinations: destinations)
            draft.calendarID = "other"
            draft.title = " 复盘 "
            draft.location = "会议室"
            draft.notes = "第一项\n第二项"
            let start = draft.start
            let end = draft.end
            var calls: [String] = []
            do {
                try draft.submit(to: destinations) { _, _ in
                    calls.append("failed")
                    throw Failure.rejected
                } refresh: { calls.append("unexpected") }
            } catch Failure.rejected {}
            TestCase.expectEqual(draft.state, .editing)
            TestCase.expectEqual(draft.title, " 复盘 ")
            TestCase.expectEqual(draft.calendarID, "other")
            let saved = try draft.submit(to: destinations) { id, event in
                calls.append(id)
                TestCase.expectEqual(draft.state, .saving)
                TestCase.expectEqual(event, WorkspaceCalendarEvent(title: "复盘", start: start, end: end,
                    isAllDay: false, url: nil, location: "会议室", notes: "第一项\n第二项"))
                let nested = try draft.submit(to: destinations, write: { _, _ in calls.append("unexpected") },
                                              refresh: { calls.append("unexpected") })
                TestCase.expectEqual(nested, false)
            } refresh: { calls.append("refresh") }
            TestCase.expectEqual(saved, true)
            TestCase.expectEqual(draft.state, .saved)
            let repeated = try draft.submit(to: destinations, write: { _, _ in calls.append("unexpected") },
                                            refresh: { calls.append("unexpected") })
            TestCase.expectEqual(repeated, false)
            TestCase.expectEqual(calls, ["failed", "other", "refresh"])
        }

        TestCase.run("深夜默认时段切换全天只选一天，往返切换保留原结束时间和手选结束日") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 23, minute: 10))!
            let draft = LocalCalendarEventDraft(destinations: targets(), now: now, calendar: calendar)
            let midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19))!
            TestCase.expectEqual(draft.start, midnight.addingTimeInterval(-1_800))
            TestCase.expectEqual(draft.end, midnight.addingTimeInterval(1_800))
            draft.isAllDay = true
            TestCase.expectEqual(calendar.isDate(draft.start, inSameDayAs: draft.end), true)
            draft.end = midnight
            draft.isAllDay = false
            TestCase.expectEqual(draft.end, midnight.addingTimeInterval(1_800))
            draft.isAllDay = true
            TestCase.expectEqual(draft.end, midnight)
            draft.moveStart(to: midnight)
            TestCase.expectEqual(draft.end, calendar.date(byAdding: .day, value: 1, to: midnight)!)
            draft.isAllDay = false
            draft.end = calendar.date(byAdding: .day, value: 1, to: midnight)!
            draft.isAllDay = true
            TestCase.expectEqual(draft.end, midnight)
            draft.isAllDay = false
            TestCase.expectEqual(draft.end, midnight.addingTimeInterval(86_400))
        }

        TestCase.run("全天结束日包含当天，夏令时切换与多日事件按当地午夜写入") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
            let first = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
            let next = calendar.date(from: DateComponents(year: 2026, month: 3, day: 9))!
            let destinations = targets()
            for dayCount in [1, 3] {
                let draft = LocalCalendarEventDraft(destinations: destinations, now: first, calendar: calendar)
                draft.title = "全天工作坊"
                draft.isAllDay = true
                draft.moveStart(to: first.addingTimeInterval(12 * 3_600))
                draft.end = calendar.date(byAdding: .day, value: dayCount - 1, to: first)!
                var written: WorkspaceCalendarEvent?
                try draft.submit(to: destinations, write: { _, event in written = event }, refresh: {})
                TestCase.expectEqual(written?.isAllDay, true)
                TestCase.expectEqual(written?.start, first)
                TestCase.expectEqual(written?.end, calendar.date(byAdding: .day, value: dayCount - 1, to: next))
                TestCase.expectNil(written?.location)
                TestCase.expectNil(written?.notes)
            }
            TestCase.expectEqual(next.timeIntervalSince(first), 23 * 3_600)
        }

        TestCase.run("保存后按原七个自然日刷新，区间外日程可保存，工作台按时间合并显示") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 9, minute: 10))!
            let range = WorkspaceCalendarAgenda.localQueryRange(now: now, calendar: calendar)
            TestCase.expectEqual(range.lowerBound, calendar.date(from: DateComponents(year: 2026, month: 12, day: 18))!)
            TestCase.expectEqual(range.upperBound, calendar.date(from: DateComponents(year: 2026, month: 12, day: 25))!)
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
            let remote = WorkspaceCalendarEvent(title: "企微", start: tomorrow, end: tomorrow.addingTimeInterval(600),
                                                isAllDay: false, url: nil)
            let destinations = targets()
            var stored: [WorkspaceCalendarEvent] = []
            var refreshes: [[String]] = []
            for (title, start) in [("明天", tomorrow.addingTimeInterval(3_600)), ("区间外", range.upperBound), ("今天", now)] {
                let draft = LocalCalendarEventDraft(destinations: destinations, now: now, calendar: calendar)
                draft.title = title
                draft.moveStart(to: start)
                try draft.submit(to: destinations) { id, event in
                    TestCase.expectEqual(id, work.id)
                    TestCase.expectEqual(event.start, start)
                    TestCase.expectEqual(event.end, start.addingTimeInterval(3_600))
                    stored.append(event)
                } refresh: {
                    let local = stored.filter { $0.start < range.upperBound && $0.end > range.lowerBound }
                    let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.local: local, .weCom: [remote]],
                                                         activeProviders: [.local, .weCom], now: now, calendar: calendar)
                    refreshes.append(agenda.days.flatMap(\.events).map(\.title))
                }
            }
            TestCase.expectEqual(stored.count, 3)
            TestCase.expectEqual(refreshes, [["企微", "明天"], ["企微", "明天"], ["今天", "企微", "明天"]])
        }

        TestCase.run("日历颜色解析、越界归一与缺省兜底") {
            let green = CalendarColor(red: 0, green: 0.6, blue: 0.2)
            TestCase.expectEqual(green.hex, "009933FF")
            TestCase.expectEqual(CalendarColor.parse(hex: "#009933")?.hex, "009933FF")
            TestCase.expectEqual(CalendarColor.parse(hex: "00993380")?.alpha, 128.0 / 255.0)
            TestCase.expectNil(CalendarColor.parse(hex: nil))
            TestCase.expectNil(CalendarColor.parse(hex: "00993"))
            TestCase.expectNil(CalendarColor.parse(hex: "GG9933FF"))
            TestCase.expectEqual(CalendarColor(red: 2, green: -1, blue: .nan, alpha: 3).hex, "FF0000FF")
            TestCase.expectNil(readOnly.selectionItem.color)
            let colored = LocalCalendarSource(id: "green", calendarTitle: "立碑", accountTitle: "",
                                              allowsContentModifications: true, color: green)
            TestCase.expectEqual(colored.selectionItem.color, green)
        }

        TestCase.run("事件颜色写入、旧缓存兼容与多日历区分") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let green = CalendarColor(red: 0, green: 0.6, blue: 0.2)
            let blue = CalendarColor(red: 0, green: 0, blue: 1)
            let colored = WorkspaceCalendarEvent(title: "立碑", start: start, end: start.addingTimeInterval(3_600),
                                                 isAllDay: false, url: nil, calendarName: "立碑",
                                                 calendarColor: green)
            let other = WorkspaceCalendarEvent(title: "会议", start: start.addingTimeInterval(60),
                                               end: start.addingTimeInterval(3_660), isAllDay: false, url: nil,
                                               calendarName: "其他", calendarColor: blue)
            let plain = WorkspaceCalendarEvent(title: "无来源颜色", start: start, end: start.addingTimeInterval(600),
                                               isAllDay: false, url: nil)
            let data = try JSONEncoder().encode(colored)
            var fields = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            fields.removeValue(forKey: "calendarColor")
            let legacy = try JSONDecoder().decode(WorkspaceCalendarEvent.self,
                                                  from: JSONSerialization.data(withJSONObject: fields))
            TestCase.expectNil(legacy.calendarColor)
            TestCase.expectEqual(legacy.title, "立碑")
            let decoded = try JSONDecoder().decode(WorkspaceCalendarEvent.self, from: data)
            TestCase.expectEqual(decoded.title, "立碑")
            TestCase.expectNil(decoded.calendarColor)
            TestCase.expectEqual(colored.calendarColor, green)
            TestCase.expectEqual(WorkspaceCalendarEvent(title: colored.title, start: colored.start,
                                                        end: colored.end, isAllDay: false, url: nil,
                                                        calendarName: colored.calendarName,
                                                        calendarColor: blue) == colored, true)
            TestCase.expectEqual(colored.calendarColor == other.calendarColor, false)
            TestCase.expectNil(plain.calendarColor)
            TestCase.expectEqual(WorkspaceCalendarEvent.ordered(colored, other), true)
        }
    }
}
