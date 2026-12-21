import Foundation
import NotchUsageCore

@MainActor
enum WeComCalendarTests {
    static func run() {
        TestCase.run("手动保存企微日历凭证，新的应用实例可以恢复，断开后清除") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }

            let store = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            TestCase.expectEqual(try store.load() == nil, true)
            try store.save(.init(account: "fixture@example.test", password: "fixture-initial"))
            try store.save(.init(account: "fixture@example.test", password: "fixture-renewed"))

            let relaunched = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            let saved = try relaunched.load()
            TestCase.expectEqual(saved?.account == "fixture@example.test" && saved?.password == "fixture-renewed", true)
            let file = root.appendingPathComponent("Nexus/wecom-calendar.json")
            let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
            TestCase.expectEqual(permissions?.intValue, 0o600)
            try relaunched.clear()
            try relaunched.clear()
            TestCase.expectEqual(try store.load() == nil, true)
        }

        TestCase.run("拒绝读取权限过宽的企微凭证文件") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }

            let store = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            try store.save(.init(account: "fixture@example.test", password: "fixture-only"))
            let file = root.appendingPathComponent("Nexus/wecom-calendar.json")
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            TestCase.expectEqual((try? store.load()) == nil, true)
        }

        TestCase.run("重启后恢复同一企微账号的日历列表，断开时清除列表") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }

            let account = "fixture@example.test"
            let fetchedAt = Date(timeIntervalSince1970: 2_000_000_000)
            let source = WeComCalendarSource(id: "fixture-id", title: "工作日历")
            let store = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            try store.save(.init(account: account, password: "fixture-password"))
            TestCase.expectEqual(try store.loadSources(for: account) == nil, true)
            try store.saveSources([source], for: account, fetchedAt: fetchedAt)

            let relaunched = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            let restored = try relaunched.loadSources(for: account)
            TestCase.expectEqual(restored?.sources.map(\.title), [source.title])
            TestCase.expectEqual(restored?.isFresh(at: fetchedAt.addingTimeInterval(899)), true)
            TestCase.expectEqual(restored?.isFresh(at: fetchedAt.addingTimeInterval(900)), false)
            TestCase.expectEqual(try relaunched.loadSources(for: "other@example.test") == nil, true)
            let cache = root.appendingPathComponent("Nexus/wecom-calendar-sources.json")
            let permissions = try FileManager.default.attributesOfItem(atPath: cache.path)[.posixPermissions] as? NSNumber
            TestCase.expectEqual(permissions?.intValue, 0o600)
            TestCase.expectEqual(try Data(contentsOf: cache).range(of: Data("fixture-password".utf8)) == nil, true)

            try relaunched.clear()
            TestCase.expectEqual(try relaunched.loadSources(for: account) == nil, true)
        }

        TestCase.run("重启只恢复同一企微账号和同一日历的近期日程，断开时清除") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }

            let account = "fixture@example.test"
            let fetchedAt = Date(timeIntervalSince1970: 2_000_000_000)
            let upcoming = WorkspaceCalendarEvent(title: "例会", start: fetchedAt.addingTimeInterval(60),
                                                  end: fetchedAt.addingTimeInterval(600), isAllDay: false,
                                                  url: URL(string: "https://meeting.example.test/join"), location: "会议室")
            let ended = WorkspaceCalendarEvent(title: "已结束", start: fetchedAt.addingTimeInterval(-600),
                                               end: fetchedAt.addingTimeInterval(-60), isAllDay: false, url: nil)
            let first = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            try first.save(.init(account: account, password: "fixture-only"))
            try first.saveAgenda([ended, upcoming], for: account, sourceID: "primary", fetchedAt: fetchedAt)

            let relaunched = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            let restored = try relaunched.loadAgenda(for: account, sourceID: "primary")
            TestCase.expectEqual(restored?.events, [upcoming])
            TestCase.expectEqual(restored?.isUsable(at: fetchedAt.addingTimeInterval(86399)), true)
            TestCase.expectEqual(restored?.isUsable(at: fetchedAt.addingTimeInterval(86400)), false)
            TestCase.expectEqual(try relaunched.loadAgenda(for: account, sourceID: "other") == nil, true)
            TestCase.expectEqual(try relaunched.loadAgenda(for: "other@example.test", sourceID: "primary") == nil, true)
            let cache = root.appendingPathComponent("Nexus/wecom-calendar-agenda.json")
            let permissions = try FileManager.default.attributesOfItem(atPath: cache.path)[.posixPermissions] as? NSNumber
            TestCase.expectEqual(permissions?.intValue, 0o600)
            TestCase.expectEqual(try Data(contentsOf: cache).range(of: Data("fixture-only".utf8)) == nil, true)

            try relaunched.clear()
            TestCase.expectEqual(try relaunched.loadAgenda(for: account, sourceID: "primary") == nil, true)
        }

        TestCase.run("CalDAV 缓存所有邀请并且只隐藏本人拒绝的日程") {
            let account = "owner@example.test"
            let zone = TimeZone(secondsFromGMT: 0)!
            let start = ISO8601DateFormatter().date(from: "2032-01-15T00:00:00Z")!
            let range = start..<start.addingTimeInterval(24 * 3_600)
            let samples = [
                ("未回复", "ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:owner@example.test"),
                ("接受", "ATTENDEE;PARTSTAT=ACCEPTED:mailto:owner@example.test"),
                ("待定", "ATTENDEE;PARTSTAT=TENTATIVE:mailto:owner@example.test"),
                ("拒绝", "ATTENDEE;PARTSTAT=\"declined\":MAILTO:OWNER%40example.test"),
                ("他人拒绝", "ATTENDEE;PARTSTAT=DECLINED:mailto:other@example.test"),
                ("未提供状态", "ATTENDEE:mailto:owner@example.test"),
            ]
            let documents = samples.enumerated().map { index, sample in
                """
                BEGIN:VCALENDAR
                BEGIN:VEVENT
                UID:invite-\(index)
                SUMMARY:\(sample.0)
                DTSTART:20320115T0\(index + 1)0000Z
                DTEND:20320115T0\(index + 2)0000Z
                \(sample.1)
                END:VEVENT
                END:VCALENDAR
                """
            }
            let events = WorkspaceCalendarEvent.parse(documents, in: range, timeZone: zone, attendeeAccount: account)
            TestCase.expectEqual(events.map(\.title), samples.map(\.0))

            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            try store.saveAgenda(events, for: account, sourceID: "primary", fetchedAt: start)
            let restored = try store.loadAgenda(for: account, sourceID: "primary")?.events ?? []
            TestCase.expectEqual(restored.map(\.title), samples.map(\.0))
            let agenda = WorkspaceCalendarAgenda(events: restored, now: start)
            TestCase.expectEqual(agenda.days.flatMap(\.events).map(\.title), samples.map(\.0).filter { $0 != "拒绝" })
        }

        TestCase.run("CalDAV 缺失、空白、未知或冲突回复的本人邀请仍按待回复展示") {
            let account = "owner@example.test"
            let zone = TimeZone(secondsFromGMT: 0)!
            let start = ISO8601DateFormatter().date(from: "2032-01-15T00:00:00Z")!
            let range = start..<start.addingTimeInterval(24 * 3_600)
            let samples: [(title: String, attendees: String, status: String?)] = [
                ("缺少状态", "ATTENDEE:mailto:owner@example.test", "NEEDS-ACTION"),
                ("空白状态", "ATTENDEE;PARTSTAT=:mailto:owner@example.test", "NEEDS-ACTION"),
                ("未知状态", "ATTENDEE;PARTSTAT=DELEGATED:mailto:owner@example.test", "NEEDS-ACTION"),
                ("小写下划线", "ATTENDEE;partstat=\"needs_action\":mailto:owner@example.test", "NEEDS-ACTION"),
                ("他人拒绝", "ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:owner@example.test\r\n"
                    + "ATTENDEE;PARTSTAT=DECLINED:mailto:other@example.test", "NEEDS-ACTION"),
                ("无本人参会人", "ATTENDEE;PARTSTAT=DECLINED:mailto:other@example.test", nil),
                ("重复冲突", "ATTENDEE;PARTSTAT=DECLINED:mailto:owner@example.test\r\n"
                    + "ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:owner@example.test", nil),
                ("重复都拒绝", "ATTENDEE;PARTSTAT=DECLINED:mailto:owner@example.test\r\n"
                    + "ATTENDEE;PARTSTAT=DECLINED:mailto:owner@example.test", "DECLINED")
            ]
            let documents = samples.enumerated().map { index, sample in
                """
                BEGIN:VCALENDAR
                BEGIN:VEVENT
                UID:edge-\(index)
                SUMMARY:\(sample.title)
                DTSTART:20320115T\(String(format: "%02d", index + 1))0000Z
                DTEND:20320115T\(String(format: "%02d", index + 2))0000Z
                \(sample.attendees)
                END:VEVENT
                END:VCALENDAR
                """
            }
            let events = WorkspaceCalendarEvent.parse(documents, in: range, timeZone: zone, attendeeAccount: account)
            TestCase.expectEqual(events.map(\.participationStatus?.rawValue), samples.map(\.status))
            TestCase.expectEqual(events.map(\.isVisibleInWorkspaceAgenda),
                                 samples.map { $0.title != "重复都拒绝" })
            let agenda = WorkspaceCalendarAgenda(events: events, now: start)
            TestCase.expectEqual(agenda.days.flatMap(\.events).map(\.title),
                                 samples.map(\.title).filter { $0 != "重复都拒绝" })

            let encoded = try JSONEncoder().encode(events)
            let legacy = String(decoding: encoded, as: UTF8.self)
                .replacingOccurrences(of: #""NEEDS-ACTION""#, with: #""""#)
                .replacingOccurrences(of: #""DECLINED""#, with: #""unknown""#)
            let decoded = try JSONDecoder().decode([WorkspaceCalendarEvent].self, from: Data(legacy.utf8))
            TestCase.expectEqual(decoded.map(\.participationStatus),
                                 events.map { $0.participationStatus == .declined ? .needsAction : $0.participationStatus })
        }

        TestCase.run("浮层按日期和开始时间倒序，同一天只出现一次，跨天和未回复日程不丢失") {
            let now = try Date("2026-12-21T05:51:00Z", strategy: .iso8601)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            func make(_ title: String, _ start: String, _ finish: String,
                      _ status: WorkspaceCalendarEvent.ParticipationStatus?, allDay: Bool = false) throws -> WorkspaceCalendarEvent {
                try WorkspaceCalendarEvent(title: title, start: Date(start, strategy: .iso8601),
                                           end: Date(finish, strategy: .iso8601), isAllDay: allDay,
                                           url: nil, participationStatus: status)
            }
            let events = try [
                make("跨天", "2026-12-17T16:00:00Z", "2026-12-24T16:00:00Z", nil, allDay: true),
                make("今天下午", "2026-12-21T07:00:00Z", "2026-12-21T08:00:00Z", .needsAction),
                make("今天傍晚", "2026-12-21T09:30:00Z", "2026-12-21T10:30:00Z", .accepted),
                make("周四", "2026-12-24T07:00:00Z", "2026-12-24T09:00:00Z", .needsAction),
                make("周二早会", "2026-12-22T06:00:00Z", "2026-12-22T07:00:00Z", .needsAction),
                make("周二晚会", "2026-12-22T09:00:00Z", "2026-12-22T10:00:00Z", nil),
                make("本人拒绝", "2026-12-23T09:00:00Z", "2026-12-23T10:00:00Z", .declined)
            ]
            for sample in [events, Array(events.reversed())] {
                let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.weCom: sample], activeProviders: [.weCom],
                                                     now: now, calendar: calendar)
                let groups = agenda.daysForDisplay
                TestCase.expectEqual(groups.map { calendar.component(.day, from: $0.date) }, [24, 22, 21])
                TestCase.expectEqual(groups.map { $0.events.map(\.title) },
                                     [["周四"], ["周二晚会", "周二早会"], ["今天傍晚", "今天下午", "跨天"]])
            }
            let short = WorkspaceCalendarAgenda(events: Array(events.prefix(3)), now: now, calendar: calendar)
            TestCase.expectEqual(short.daysForDisplay.flatMap(\.events).map(\.title),
                                 ["今天傍晚", "今天下午", "跨天"])
        }

        TestCase.run("周日晚刷新后，两场未回复的周二例会从多日历缓存恢复并按时间倒序展示") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-20T14:36:00Z", strategy: .iso8601)
            let range = WorkspaceCalendarAgenda.localQueryRange(now: now, calendar: calendar)
            let account = "owner@example.test"
            let meetings = """
                BEGIN:VCALENDAR
                BEGIN:VEVENT
                UID:weekly-1
                SUMMARY:第一场周会
                DTSTART;TZID=TZ08:20261201T140000
                DTEND;TZID=TZ08:20261201T150000
                RRULE:FREQ=WEEKLY;BYDAY=TU;BYHOUR=14;BYMINUTE=0;BYSECOND=0
                ATTENDEE;PARTSTAT=DECLINED:mailto:other@example.test
                ATTENDEE:mailto:owner@example.test
                END:VEVENT
                BEGIN:VEVENT
                UID:weekly-2
                SUMMARY:第二场周会
                DTSTART;TZID=Asia/Shanghai:20261208T170000
                DTEND;TZID=Asia/Shanghai:20261208T180000
                RRULE:FREQ=WEEKLY;BYDAY=TU
                ATTENDEE;PARTSTAT=DECLINED:mailto:other@example.test
                END:VEVENT
                END:VCALENDAR
                """
            let weekly = WorkspaceCalendarEvent.parse([meetings], in: range, timeZone: calendar.timeZone,
                                                       attendeeAccount: account)
            TestCase.expectEqual(weekly.map(\.participationStatus), [.needsAction, nil])
            TestCase.expectEqual(weekly.map { calendar.component(.hour, from: $0.start) }, [14, 17])
            let local = (1...3).map { index in
                let start = now.addingTimeInterval(Double(index) * 100)
                return WorkspaceCalendarEvent(title: "本地\(index)", start: start, end: start + 60,
                                              isAllDay: false, url: nil)
            }
            let monday = WorkspaceCalendarEvent(title: "已接受", start: now + 43200, end: now + 46800,
                                                isAllDay: false, url: nil, participationStatus: .accepted)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            try store.saveAgendas([
                "work": .init(events: weekly, fetchedAt: now),
                "shared": .init(events: [monday], fetchedAt: now),
                "off": .init(events: [local[0]], fetchedAt: now)
            ], for: account)
            let restored = try FileWeComCalendarCredentialStore(applicationSupportRoot: root).loadAgendas(for: account)
            let events = WeComCalendarAgendaSnapshot.mergedEvents(
                from: restored.mapValues(\.events), selected: ["work", "shared"], sources: [], now: now + 1
            )
            let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.local: local, .weCom: events],
                                                 activeProviders: [.local, .weCom], now: now + 1, calendar: calendar)
            TestCase.expectEqual(agenda.later.map(\.title), ["已接受", "第一场周会", "第二场周会"])
            let groups = agenda.daysForDisplay
            let rows = groups.flatMap(\.events)
            TestCase.expectEqual(rows.prefix(3).map(\.title), ["第二场周会", "第一场周会", "已接受"])
            TestCase.expectEqual(groups.first { $0.events.first?.title == "第二场周会" }?.date,
                                 calendar.date(byAdding: .day, value: 2, to: range.lowerBound))
            TestCase.expectEqual(rows.count, 6)
            TestCase.expectEqual(Set(rows), Set(agenda.days.flatMap(\.events)))

            let cli = WorkspaceCalendarEvent(title: "另一来源未回复", start: now + 172800, end: now + 176400,
                                             isAllDay: false, url: nil)
            let mixed = WorkspaceCalendarAgenda(
                eventsByProvider: [.local: local, .weCom: events, .weComCLI: [cli]],
                activeProviders: [.local, .weCom, .weComCLI], now: now + 1, calendar: calendar
            )
            let displayed = mixed.daysForDisplay.flatMap(\.events)
            TestCase.expectEqual(displayed.prefix(3).map(\.title), ["另一来源未回复", "第二场周会", "第一场周会"])
            TestCase.expectEqual(displayed.count, mixed.count)
            TestCase.expectEqual(Set(displayed), Set(mixed.days.flatMap(\.events)))
        }

        TestCase.run("相同场次重新邀请后，旧版的拒绝不会覆盖新版未回复，最新明确拒绝仍隐藏") {
            let now = try Date("2026-12-21T00:00:00Z", strategy: .iso8601)
            let account = "owner@example.test"
            func invitation(_ sequence: Int, _ response: String) -> [WorkspaceCalendarEvent] {
                let text = """
                    BEGIN:VCALENDAR
                    BEGIN:VEVENT
                    UID:renewed
                    SEQUENCE:\(sequence)
                    SUMMARY:例会
                    DTSTART:20261215T060000Z
                    DTEND:20261215T070000Z
                    RRULE:FREQ=WEEKLY;BYDAY=TU
                    ATTENDEE\(response):mailto:owner@example.test
                    END:VEVENT
                    END:VCALENDAR
                    """
                return WorkspaceCalendarEvent.parse([text], in: now..<(now + 7 * 86400), timeZone: .gmt,
                                                    attendeeAccount: account)
            }
            let declined = invitation(2, ";PARTSTAT=DECLINED")
            for response in ["", ";PARTSTAT=NEEDS-ACTION"] {
                let pending = invitation(3, response)
                for pair in [[pending, declined], [declined, pending]] {
                    let restored = try JSONDecoder().decode([[WorkspaceCalendarEvent]].self, from: JSONEncoder().encode(pair))
                    let merged = WeComCalendarAgendaSnapshot.mergedEvents(
                        from: ["a": restored[0], "b": restored[1]], selected: ["a", "b"], sources: [], now: now)
                    let rows = WorkspaceCalendarAgenda(events: merged, now: now).daysForDisplay.flatMap(\.events)
                    TestCase.expectEqual(rows.map(\.participationStatus), [.needsAction])
                }
                let laterDecline = invitation(4, ";PARTSTAT=DECLINED")
                let merged = WeComCalendarAgendaSnapshot.mergedEvents(
                    from: ["a": pending + laterDecline], selected: ["a"], sources: [], now: now)
                TestCase.expectEqual(WorkspaceCalendarAgenda(events: merged, now: now).isEmpty, true)
            }
        }

        TestCase.run("收件箱旧邀请不会复活已拒绝或已取消场次，其他人的回复不会覆盖周会") {
            let now = try Date("2026-12-20T14:36:00Z", strategy: .iso8601)
            let range = now..<(now + 7 * 86400)
            let account = "owner@example.test"
            func message(_ uid: String, _ method: String, _ fields: String) -> (text: String, resourceURL: URL?) {
                let text = """
                    BEGIN:VCALENDAR
                    METHOD:\(method)
                    BEGIN:VEVENT
                    UID:\(uid)
                    SUMMARY:\(uid)
                    DTSTART:20261222T060000Z
                    DTEND:20261222T070000Z
                    \(fields)
                    END:VEVENT
                    END:VCALENDAR
                    """
                return (text, nil)
            }
            let calendar = [
                message("拒绝", "REQUEST", "ATTENDEE;PARTSTAT=DECLINED:mailto:owner@example.test"),
                message("取消", "REQUEST", "STATUS:CANCELLED")
            ]
            let pending = "ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:owner@example.test"
            let inbox = [
                message("拒绝", "REQUEST", pending),
                message("取消", "REQUEST", pending),
                message("撤回", "CANCEL", "SEQUENCE:2"),
                message("撤回", "REQUEST", "SEQUENCE:1\n" + pending),
                message("他人回执", "REPLY", "ATTENDEE;PARTSTAT=DECLINED:mailto:other@example.test"),
                message("周会", "REQUEST", "RRULE:FREQ=DAILY;COUNT=2\nATTENDEE:mailto:owner@example.test"),
                message("周会", "CANCEL", "RECURRENCE-ID:20261223T060000Z"),
                message("周会", "REPLY", "RECURRENCE-ID:20261222T060000Z\nATTENDEE;PARTSTAT=DECLINED:mailto:other@example.test")
            ]
            let events = WorkspaceCalendarEvent.parseCalDAV(calendar, in: range, timeZone: .gmt,
                                                           attendeeAccount: account, inbox: inbox)
            let agenda = WorkspaceCalendarAgenda(events: events, now: now)
            TestCase.expectEqual(agenda.later.map(\.title), ["周会"])
            TestCase.expectEqual(agenda.later.first?.start, try Date("2026-12-22T06:00:00Z", strategy: .iso8601))
            TestCase.expectEqual(agenda.later.first?.participationStatus, .needsAction)
            TestCase.expectNil(agenda.later.first?.calDAVInvitation)
            let mirrored = WorkspaceCalendarEvent.parseCalDAV(
                [message("周会", "REQUEST", "ATTENDEE;PARTSTAT=DECLINED:mailto:other@example.test")],
                in: range, timeZone: .gmt, attendeeAccount: account
            )
            let merged = WeComCalendarAgendaSnapshot.mergedEvents(
                from: ["a": events, "b": mirrored], selected: ["a", "b"], sources: [], now: now
            )
            let displayed = WorkspaceCalendarAgenda(events: merged, now: now).later
            TestCase.expectEqual(displayed.map(\.title), ["周会"])
            TestCase.expectEqual(displayed.first?.calDAVSourceID, "b")
        }

        TestCase.run("CalDAV 回复只改本人待回复的邀请，保留同一资源里的其他场次和参与人") {
            let account = "owner@example.test"
            let zone = TimeZone(secondsFromGMT: 0)!
            let start = ISO8601DateFormatter().date(from: "2032-01-15T00:00:00Z")!
            let range = start..<start.addingTimeInterval(24 * 3_600)
            let resource = URL(string: "https://caldav.wecom.work/calendar/fixture/occurrences.ics")!
            let document = [
                "BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VEVENT", "UID:series",
                "DTSTART:20320114T020000Z", "DTEND:20320114T030000Z", "RRULE:FREQ=DAILY;COUNT=3",
                "ORGANIZER:mailto:host@example.test", "ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:owner@example.test",
                "SUMMARY:例会", "END:VEVENT", "BEGIN:VEVENT", "UID:series", "RECURRENCE-ID:20320115T020000Z",
                "DTSTART:20320115T030000Z", "DTEND:20320115T040000Z", "ORGANIZER:mailto:host@example.test",
                "ATTENDEE;CN=\"测试;同事\";PARTSTAT=\"NEEDS-ACTION\":mailto:owner@exam", " ple.test",
                "ATTENDEE;PARTSTAT=ACCEPTED:mailto:other@example.test", "SUMMARY:改期一场", "END:VEVENT",
                "END:VCALENDAR", ""
            ].joined(separator: "\r\n")
            let events = WorkspaceCalendarEvent.parseCalDAV(
                [(text: document, resourceURL: resource)], in: range, timeZone: zone, attendeeAccount: account
            )
            TestCase.expectEqual(events.count, 1)
            guard let event = events.first else { return }
            TestCase.expectEqual(event.title, "改期一场")
            let reply = try WorkspaceCalendarEvent.calDAVReplyPayload(
                in: document, for: event, response: .tentative, attendeeAccount: account, timeZone: zone
            )
            TestCase.expectEqual(reply.replacingOccurrences(of: "\r\n ", with: "")
                .contains("ATTENDEE;CN=\"测试;同事\";PARTSTAT=TENTATIVE:mailto:owner@example.test"), true)
            TestCase.expectEqual(reply.contains("ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:owner@example.test\r\nSUMMARY:例会"), true)
            TestCase.expectEqual(reply.contains("ATTENDEE;PARTSTAT=ACCEPTED:mailto:other@example.test\r\n"), true)
            TestCase.expectEqual(WorkspaceCalendarEvent.calDAVReplyStatus(in: reply, for: event, attendeeAccount: account, timeZone: zone), .tentative)
            TestCase.expectEqual((try? WorkspaceCalendarEvent.calDAVReplyPayload(
                in: reply, for: event, response: .declined, attendeeAccount: account, timeZone: zone
            )) == nil, true)
        }

        TestCase.run("迁移到本机日历时保留卡片，清除旧企微远程地址") {
            let data = Data("""
            {
              "codexUsageEnabled": true,
              "tickTickTasksEnabled": true,
              "quickAddEnabled": true,
              "appearance": "system",
              "weComCalendarEnabled": true,
              "weComCalendarSourceID": "https://caldav.wecom.work/calendar/example/"
            }
            """.utf8)
            let migrated = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(migrated.calendarEnabled, true)
            TestCase.expectEqual(migrated.calendarProviders, [.local])
            TestCase.expectEqual(migrated.localCalendarSourceIDs, [])
            TestCase.expectEqual(migrated.weComCalendarSourceIDs, [])
        }

        TestCase.run("企微 CalDAV 保留旧单选，可多选并记住全部取消") {
            let old = Data("""
            {
              "codexUsageEnabled": true,
              "tickTickTasksEnabled": true,
              "quickAddEnabled": true,
              "appearance": "system",
              "calendarEnabled": true,
              "calendarProvider": "weCom",
              "weComCalendarSourceID": "primary",
              "weComCLICalendarSourceID": "cli"
            }
            """.utf8)
            let decoder = JSONDecoder()
            let encoder = JSONEncoder()
            var preferences = try decoder.decode(PopupWorkspacePreferences.self, from: old)
            TestCase.expectEqual(preferences.weComCalendarSourceIDs, ["primary"])
            preferences.weComCalendarSourceIDs.insert("shared")
            preferences = try decoder.decode(PopupWorkspacePreferences.self, from: encoder.encode(preferences))
            TestCase.expectEqual(preferences.weComCalendarSourceIDs, ["primary", "shared"])
            TestCase.expectEqual(preferences.weComCLICalendarSourceID, "cli")
            preferences.weComCalendarSourceIDs = []
            let cleared = try decoder.decode(PopupWorkspacePreferences.self, from: encoder.encode(preferences))
            TestCase.expectEqual(cleared.weComCalendarSourceIDs, [])
        }

        TestCase.run("迁移时本地和企微 CalDAV 同时启用，并记住关闭的来源") {
            let old = Data("""
            {
              "codexUsageEnabled": true,
              "tickTickTasksEnabled": true,
              "quickAddEnabled": true,
              "appearance": "system",
              "calendarEnabled": true,
              "calendarProvider": "local",
              "localCalendarSourceIDs": ["local"],
              "weComCalendarSourceIDs": ["caldav"],
              "weComCLICalendarSourceID": "cli"
            }
            """.utf8)
            let decoder = JSONDecoder()
            let encoder = JSONEncoder()
            var preferences = try decoder.decode(PopupWorkspacePreferences.self, from: old)
            TestCase.expectEqual(preferences.activeCalendarProviders, [.local, .weCom])
            preferences.calendarProviders.remove(.weCom)
            preferences = try decoder.decode(PopupWorkspacePreferences.self, from: encoder.encode(preferences))
            TestCase.expectEqual(preferences.activeCalendarProviders, [.local])
            TestCase.expectEqual(preferences.weComCalendarSourceIDs, ["caldav"])
            TestCase.expectEqual(preferences.weComCLICalendarSourceID, "cli")
            preferences.calendarProviders = []
            preferences = try decoder.decode(PopupWorkspacePreferences.self, from: encoder.encode(preferences))
            TestCase.expectEqual(preferences.activeCalendarProviders, [])
            preferences.calendarProviders = [.local, .weCom]
            preferences.calendarEnabled = false
            TestCase.expectEqual(preferences.activeCalendarProviders, [])
        }

        TestCase.run("日历搜索按名称和账户筛选，不改变已选摘要或可用范围") {
            let selection = CalendarSelection(items: [
                .init(id: "1", title: "家庭", account: "iCloud"),
                .init(id: "2", title: "家庭", account: "Exchange"),
                .init(id: "3", title: "出差"),
                .init(id: "4", title: "任务")
            ], selectedIDs: ["2", "3", "4"])
            TestCase.expectEqual(selection.matching("  ICLOUD ").map(\.id), ["1"])
            TestCase.expectEqual(selection.matching("家庭").map(\.id), ["1", "2"])
            TestCase.expectEqual(selection.matching(" ").count, 4)
            TestCase.expectEqual(selection.matching("不存在").count, 0)
            TestCase.expectEqual(selection.summary, "已选 3 个 · 家庭、出差等")
            TestCase.expectEqual(selection.availableIDs, ["1", "2", "3", "4"])
        }

        TestCase.run("关闭工作台日历后调整各来源，重新打开时保留选择") {
            var preferences = PopupWorkspacePreferences(calendarEnabled: false)
            preferences.calendarProviders = [.local, .weCom, .weComCLI]
            preferences.localCalendarSourceIDs = ["a"]
            preferences.weComCalendarSourceIDs = ["b"]
            preferences.weComCLICalendarSourceID = "c"
            preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: JSONEncoder().encode(preferences))
            TestCase.expectEqual(preferences.activeCalendarProviders, [])
            preferences.calendarEnabled = true
            TestCase.expectEqual(preferences.activeCalendarProviders, [.local, .weCom, .weComCLI])
            TestCase.expectEqual(preferences.localCalendarSourceIDs, ["a"])
            TestCase.expectEqual(preferences.weComCalendarSourceIDs, ["b"])
            TestCase.expectEqual(preferences.weComCLICalendarSourceID, "c")
        }

        TestCase.run("企微多日历迁移缓存、合并排序并保留邀请所属日历") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }

            let account = "fixture@example.test"
            let now = Date(timeIntervalSince1970: 2_000_000_000)
            let primary = WeComCalendarSource(id: "primary", title: "工作")
            let shared = WeComCalendarSource(id: "shared", title: "项目")
            let other = WeComCalendarSource(id: "other", title: "未勾选")
            let sources = [primary, shared, other]
            let first = WorkspaceCalendarEvent(title: "项目邀请", start: now.addingTimeInterval(60),
                end: now.addingTimeInterval(600), isAllDay: false, url: nil, participationStatus: .needsAction)
            let later = WorkspaceCalendarEvent(title: "我的日程", start: now.addingTimeInterval(900),
                end: now.addingTimeInterval(1800), isAllDay: false, url: nil)
            let declined = WorkspaceCalendarEvent(title: "已拒绝", start: first.start, end: first.end,
                isAllDay: false, url: nil, participationStatus: .declined)
            let store = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            try store.saveAgenda([later], for: account, sourceID: primary.id, fetchedAt: now)
            var snapshots = try store.loadAgendas(for: account)
            TestCase.expectEqual(snapshots[primary.id]?.events, [later])
            snapshots[shared.id] = .init(events: [first, declined], fetchedAt: now.addingTimeInterval(1))
            snapshots[other.id] = .init(events: [first], fetchedAt: now)
            try store.saveAgendas(snapshots, for: account)
            let relaunched = FileWeComCalendarCredentialStore(applicationSupportRoot: root)
            TestCase.expectEqual(try relaunched.loadAgendas(for: "another@example.test").isEmpty, true)
            let saved = try relaunched.loadAgendas(for: account)
            TestCase.expectEqual(saved[primary.id]?.fetchedAt, now)
            TestCase.expectEqual(saved[shared.id]?.fetchedAt, now.addingTimeInterval(1))
            let bySource = saved.mapValues(\.events)
            let merged = WeComCalendarAgendaSnapshot.mergedEvents(
                from: bySource, selected: [primary.id, shared.id], sources: sources, now: now
            )
            let displayed = WorkspaceCalendarAgenda(events: merged, now: now).days.flatMap(\.events)
            TestCase.expectEqual(displayed.map(\.title), [first.title, later.title])
            TestCase.expectEqual(displayed.map(\.calDAVSourceID), [shared.id, primary.id])
            TestCase.expectEqual(displayed.map(\.calendarName), [shared.title, primary.title])
            let afterUnchecking = WeComCalendarAgendaSnapshot.mergedEvents(
                from: bySource, selected: [primary.id], sources: sources, now: now
            )
            TestCase.expectEqual(afterUnchecking.map(\.title), [later.title])
            try relaunched.clear()
            TestCase.expectEqual(try relaunched.loadAgendas(for: account).isEmpty, true)
        }

        TestCase.run("本地日历单选迁移到多选，新增来源后可一起恢复") {
            let old = Data("""
            {
              "codexUsageEnabled": true,
              "tickTickTasksEnabled": true,
              "quickAddEnabled": true,
              "appearance": "system",
              "calendarEnabled": true,
              "calendarProvider": "local",
              "localCalendarSourceID": "work"
            }
            """.utf8)
            var migrated = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: old)
            TestCase.expectEqual(migrated.localCalendarSourceIDs, ["work"])
            migrated.localCalendarSourceIDs.insert("family")
            let saved = try JSONEncoder().encode(migrated)
            let restored = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: saved)
            TestCase.expectEqual(restored.localCalendarSourceIDs, ["family", "work"])
            TestCase.expectEqual(restored.calendarEnabled, true)
        }

        TestCase.run("企微同步凭证只需账号和密码，使用固定服务器") {
            let expected = URL(string: "https://caldav.wecom.work/calendar/")
            let credential = WeComCalendarCredential(account: "calendar@example.com", password: "test-password")
            TestCase.expectEqual(credential.endpoint, expected)
        }

        TestCase.run("企微日历选择最早未结束的会议，忽略已取消日程") {
            let fixtures = """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            SUMMARY:取消的会议
            DTSTART:20261207T080000Z
            DTEND:20261207T090000Z
            STATUS:CANCELLED
            END:VEVENT
            BEGIN:VEVENT
            SUMMARY:已经结束
            DTSTART:20261207T080000Z
            DTEND:20261207T083000Z
            END:VEVENT
            BEGIN:VEVENT
            SUMMARY:会前准备
            DTSTART;VALUE=DATE:20261207
            DTEND;VALUE=DATE:20261208
            END:VEVENT
            BEGIN:VEVENT
            SUMMARY:GEO 项目\n 展示
            DTSTART;TZID=Asia/Shanghai:20261207T170000
            DTEND;TZID=Asia/Shanghai:20261207T173000
            URL:https://meeting.tencent.com/example
            END:VEVENT
            END:VCALENDAR
            """
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let formatter = ISO8601DateFormatter()
            let now = formatter.date(from: "2026-12-07T08:45:00Z")!
            let events = WorkspaceCalendarEvent.parse(fixtures, timeZone: calendar.timeZone)
            let event = WorkspaceCalendarEvent.next(in: events, now: now)
            TestCase.expectEqual(event?.title, "GEO 项目展示")
            TestCase.expectEqual(event?.start, formatter.date(from: "2026-12-07T09:00:00Z"))
            TestCase.expectEqual(event?.url?.absoluteString, "https://meeting.tencent.com/example")
        }
        TestCase.run("企微周会从重复日程原始条目生成，跳过例外并保留改期") {
            let fixtures = """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            UID:weekly
            DTSTART;TZID=TZ08:20261201T110000
            DTEND;TZID=TZ08:20261201T120000
            SUMMARY:开发周会
            LOCATION:会议室\u{005C}, 15楼
            DESCRIPTION:讨论目标\u{005C}n核对材料
            URL:https://meeting.tencent.com/example
            RRULE:FREQ=WEEKLY;WKST=SU;INTERVAL=1;BYDAY=TU
            EXDATE;TZID=TZ08:20261215T110000
            EXDATE;TZID=TZ08:20261229T110000
            END:VEVENT
            BEGIN:VEVENT
            UID:weekly
            RECURRENCE-ID;TZID=TZ08:20261222T110000
            DTSTART;TZID=TZ08:20261223T140000
            DTEND;TZID=TZ08:20261223T150000
            SUMMARY:改期的周会
            END:VEVENT
            END:VCALENDAR
            """
            let iso = ISO8601DateFormatter()
            let range = iso.date(from: "2026-12-07T00:00:00Z")!..<iso.date(from: "2027-01-01T00:00:00Z")!
            let days = WorkspaceCalendarEvent.parse([fixtures], in: range, timeZone: .gmt)
                .sorted { $0.start < $1.start }
            TestCase.expectEqual(days.map(\.title), ["开发周会", "改期的周会"])
            TestCase.expectEqual(days.map { iso.string(from: $0.start) }, ["2026-12-08T03:00:00Z", "2026-12-23T06:00:00Z"])
            TestCase.expectEqual(days.map { iso.string(from: $0.end) }, ["2026-12-08T04:00:00Z", "2026-12-23T07:00:00Z"])
            TestCase.expectEqual(days.first?.location, "会议室, 15楼")
            TestCase.expectEqual(days.first?.notes, "讨论目标\n核对材料")
            TestCase.expectEqual(days.first?.url?.host, "meeting.tencent.com")
            TestCase.expectEqual(days.last?.location, nil)
        }

        TestCase.run("系统日历里的企微邀请把会议室和入会链接分开，折叠重复信息") {
            let link = URL(string: "https://work.weixin.qq.com/webapp/tm/Example?fr=b&mc=123456789")!
            let event = WorkspaceCalendarEvent(
                title: "评审会议", start: .now, end: .now, isAllDay: false, url: link,
                location: "点击链接入会：  \(link.absoluteString)\\r\n会议室：15 楼协作厅",
                notes: """
                先看评审材料。
                \(#"\r"#)
                ................................\(#"\r"#)
                同事邀请您参加企业微信会议
                会议主题：评审会议
                会议时间：2026/12/07 16:00-17:00 (GMT+08:00) 中国标准时间 - 北京

                点击链接入会，或添加至会议列表：
                \(link.absoluteString)
                会议号：123 456 789
                入会密码：1234
                """
            )
            let details = WorkspaceCalendarEventDetails(event: event)
            TestCase.expectEqual(details.location, "15 楼协作厅")
            TestCase.expectEqual(details.meetingURL, link)
            TestCase.expectEqual(details.attachedURL, nil)
            TestCase.expectEqual(details.notes, "先看评审材料。\n\n会议号：123 456 789\n入会密码：1234")
            TestCase.expectEqual(details.fullInvitation?.contains("会议主题：评审会议"), true)
            TestCase.expectEqual(details.fullInvitation?.contains(#"\r"#), false)
        }

        TestCase.run("普通日程保留地点、备注、反斜线和附带链接") {
            let link = URL(string: "https://example.com/review")!
            let event = WorkspaceCalendarEvent(
                title: "文档评审", start: .now, end: .now, isAllDay: false, url: link,
                location: "A 座\r\n15 楼", notes: "资料见 C:\\reports\r\n会议时间：客户待确认\r请提前阅读。"
            )
            let details = WorkspaceCalendarEventDetails(event: event)
            TestCase.expectEqual(details.location, "A 座\n15 楼")
            TestCase.expectEqual(details.notes, "资料见 C:\\reports\n会议时间：客户待确认\n请提前阅读。")
            TestCase.expectEqual(details.meetingURL, nil)
            TestCase.expectEqual(details.attachedURL, link)
            TestCase.expectEqual(details.fullInvitation, nil)
        }

        TestCase.run("只有正文链接的企微邀请保留独立附件和其余会议信息") {
            let attachment = URL(string: "https://example.com/materials")!
            let event = WorkspaceCalendarEvent(
                title: "更新后的标题", start: .now, end: .now, isAllDay: false, url: attachment,
                notes: #"同事邀请你参加企业微信会议\r\n会议主题：原会议名\r\n会议时间：待定\r\n点击链接入会：https://work.weixin.qq.com/webapp/tm/Example\r\n备用链接：https://example.com/backup"#
            )
            let details = WorkspaceCalendarEventDetails(event: event)
            TestCase.expectEqual(details.location, nil)
            TestCase.expectEqual(details.meetingURL?.absoluteString, "https://work.weixin.qq.com/webapp/tm/Example")
            TestCase.expectEqual(details.attachedURL, attachment)
            TestCase.expectEqual(details.notes, "会议主题：原会议名\n会议时间：待定\n备用链接：https://example.com/backup")
        }

        TestCase.run("日历解析保留全部参会人，周期实例继承名单") {
            let fixtures = """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            UID:roster-test
            DTSTART:20261207T080000Z
            DTEND:20261207T090000Z
            SUMMARY:会议
            ATTENDEE;CN="张三: 产品;研发";SENT-BY="mailto:assistant@example.com":mailto:zhang@example.com
            ATTENDEE;CN=李四:mailto:li@example.com
            ATTENDEE;CN=李四:mailto:li@example.com
            ATTENDEE;CN:"Chen Example";CUTYPE=INDIVIDUAL;PARTSTAT=ACCEPTED:mailto:chen@example.com
            ATTENDEE;CN=王^
             '五:mailto:wang@example.com
            ATTENDEE:mailto:guest%2Bcalendar@example.com
            ATTENDEE;CUTYPE=ROOM;CN=会议室:mailto:room@example.com
            BEGIN:VALARM
            ATTENDEE;CN=提醒收件人:mailto:notification@example.com
            END:VALARM
            RRULE:FREQ=WEEKLY;COUNT=2
            END:VEVENT
            END:VCALENDAR
            """
            let roster = ["张三: 产品;研发", "李四", "Chen Example", "王\"五", "guest+calendar@example.com"]
            let iso = ISO8601DateFormatter()
            let range = iso.date(from: "2026-12-07T00:00:00Z")!..<iso.date(from: "2026-12-15T00:00:00Z")!
            TestCase.expectEqual(WorkspaceCalendarEvent.parse(fixtures, timeZone: .gmt).first?.attendees, roster)
            let occurrences = WorkspaceCalendarEvent.parse([fixtures], in: range, timeZone: .gmt)
            TestCase.expectEqual(occurrences.map(\.attendees), [roster, roster])
        }

        TestCase.run("企微会议号优先唤起腾讯会议，完整邀请保留原网址链接") {
            let invite = URL(string: "https://work.weixin.qq.com/webapp/tm/Example?fr=b&mc=123456789")!
            let native = URL(string: "wemeet://page/inmeeting?meeting_code=123456789")!
            let event = WorkspaceCalendarEvent(
                title: "评审", start: .now, end: .now, isAllDay: false, url: nil,
                notes: """
                同事邀请你参加企业微信会议
                点击链接入会，或添加至会议列表：
                \(invite.absoluteString)
                #企业微信会议：123-456-789
                """
            )
            let details = WorkspaceCalendarEventDetails(event: event)
            TestCase.expectEqual(details.nativeMeetingURL, native)
            let notes = details.linkedText(details.notes ?? "", meetingDestination: native)
            let invitation = details.linkedText(details.fullInvitation ?? "", meetingDestination: native)
            TestCase.expectEqual(notes.runs.compactMap { $0.link }, [native])
            TestCase.expectEqual(invitation.runs.compactMap { $0.link }, [invite, native])
            let webOnly = details.linkedText(details.notes ?? "", meetingDestination: invite)
            TestCase.expectEqual(webOnly.runs.compactMap { $0.link }, [invite])
        }

        TestCase.run("无对应本地日程或存在重名同时间的多条记录时不跳转") {
            let start = Date(timeIntervalSinceReferenceDate: 10_000)
            let end = start.addingTimeInterval(3_600)
            let remote = WorkspaceCalendarEvent(title: "内部沟通", start: start, end: end, isAllDay: false, url: nil)
            let same = WorkspaceCalendarEvent(title: "内部沟通", start: start, end: end, isAllDay: false, url: nil,
                                              calendarItemID: "same")
            let duplicate = WorkspaceCalendarEvent(title: "内部沟通", start: start, end: end, isAllDay: false, url: nil,
                                                   calendarItemID: "duplicate")
            let otherTime = WorkspaceCalendarEvent(title: "内部沟通", start: start, end: end.addingTimeInterval(60),
                                                   isAllDay: false, url: nil, calendarItemID: "other")
            TestCase.expectEqual(remote.matchingLocalCalendarItemID(in: [same, otherTime]), "same")
            TestCase.expectEqual(remote.matchingLocalCalendarItemID(in: [otherTime]), nil)
            TestCase.expectEqual(remote.matchingLocalCalendarItemID(in: [same, duplicate]), nil)
        }

        TestCase.run("今天包含进行中的跨夜日程，明天零点归到之后") {
            let fixtures = """
            BEGIN:VEVENT
            SUMMARY:今天的全天日程
            DTSTART;VALUE=DATE:20261207
            END:VEVENT
            BEGIN:VEVENT
            SUMMARY:跨夜进行中
            DTSTART:20261206T230000
            DTEND:20261207T020000
            END:VEVENT
            BEGIN:VEVENT
            SUMMARY:已经结束
            DTSTART:20261206T230000
            DTEND:20261207T000000
            END:VEVENT
            BEGIN:VEVENT
            SUMMARY:明天零点
            DTSTART:20261208T000000
            END:VEVENT
            """
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = ISO8601DateFormatter().date(from: "2026-12-06T17:00:00Z")!
            let events = WorkspaceCalendarEvent.parse(fixtures, timeZone: calendar.timeZone)
            let agenda = WorkspaceCalendarAgenda(events: events, now: now, calendar: calendar)
            TestCase.expectEqual(agenda.today.map(\.title), ["跨夜进行中", "今天的全天日程"])
            TestCase.expectEqual(agenda.later.map(\.title), ["明天零点"])
        }

        TestCase.run("日历时间线按本地日期分组，同一天多场日程共用一个日期") {
            let iso = ISO8601DateFormatter()
            let now = iso.date(from: "2026-12-07T02:00:00Z")!
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            func event(_ title: String, start: String, duration: TimeInterval = 3_600) -> WorkspaceCalendarEvent {
                let date = iso.date(from: start)!
                return WorkspaceCalendarEvent(title: title, start: date, end: date.addingTimeInterval(duration),
                                              isAllDay: false, url: nil)
            }
            let ongoing = event("跨夜进行中", start: "2026-12-06T15:00:00Z", duration: 43_200)
            let today = event("今天下午", start: "2026-12-07T08:00:00Z")
            let tomorrowMorning = event("明天早上", start: "2026-12-07T23:30:00Z")
            let tomorrowAfternoon = event("明天下午", start: "2026-12-08T06:00:00Z")
            let nextDay = event("后天下午", start: "2026-12-09T06:00:00Z")
            let ended = event("已结束", start: "2026-12-07T00:00:00Z")
            let agenda = WorkspaceCalendarAgenda(
                events: [nextDay, tomorrowAfternoon, ended, today, ongoing, tomorrowMorning, tomorrowMorning],
                now: now, calendar: calendar
            )
            TestCase.expectEqual(agenda.days.map(\.date), [now, tomorrowMorning.start, nextDay.start].map {
                calendar.startOfDay(for: $0)
            })
            TestCase.expectEqual(agenda.days.map(\.isToday), [true, false, false])
            TestCase.expectEqual(agenda.days.map { $0.events.map(\.title) }, [
                ["跨夜进行中", "今天下午"], ["明天早上", "明天下午"], ["后天下午"]
            ])
            TestCase.expectEqual(agenda.count, 5)

            let futureOnly = WorkspaceCalendarAgenda(events: [tomorrowMorning], now: now, calendar: calendar)
            TestCase.expectEqual(futureOnly.days.map(\.isToday), [false])
            TestCase.expectEqual(WorkspaceCalendarAgenda(events: [ended], now: now, calendar: calendar).days.count, 0)
        }

        TestCase.run("跨来源按时间合并并保留来源，空日历和关闭的来源不影响其他日程") {
            let now = Date(timeIntervalSince1970: 2_000_000_000)
            func event(_ name: String, offset: TimeInterval, status: WorkspaceCalendarEvent.ParticipationStatus? = nil)
                -> WorkspaceCalendarEvent {
                let start = now.addingTimeInterval(offset)
                return WorkspaceCalendarEvent(title: name, start: start, end: start.addingTimeInterval(600),
                                              isAllDay: false, url: nil, participationStatus: status)
            }
            let local = event("本地", offset: 600)
            let caldav = event("企微邀请", offset: 300, status: .needsAction)
            let declined = event("已拒绝", offset: 60, status: .declined)
            let cli = event("CLI", offset: 360)
            let data: [WorkspaceCalendarProvider: [WorkspaceCalendarEvent]] = [.local: [local], .weCom: [caldav, declined], .weComCLI: [cli]]
            let merged = WorkspaceCalendarAgenda(eventsByProvider: data, activeProviders: [.local, .weCom], now: now)
            let rows = merged.days.flatMap(\.events)
            TestCase.expectEqual(rows.map(\.title), ["企微邀请", "本地"])
            TestCase.expectEqual(rows.map(\.sourceProvider), [.weCom, .local])
            let onlyLocal = WorkspaceCalendarAgenda(eventsByProvider: data, activeProviders: [.local], now: now)
            TestCase.expectEqual(onlyLocal.count, 1)
            let emptyLocal = WorkspaceCalendarAgenda(eventsByProvider: [.local: [], .weCom: [caldav]],
                                                     activeProviders: [.local, .weCom], now: now)
            TestCase.expectEqual(emptyLocal.days.flatMap(\.events).map(\.sourceProvider), [.weCom])
        }

        TestCase.run("企微日程无系统颜色时仍进入工作台并保留来源") {
            let now = Date(timeIntervalSince1970: 2_000_000_100)
            let start = now.addingTimeInterval(300)
            let weComEvent = WorkspaceCalendarEvent(title: "企微周会", start: start,
                                                    end: start.addingTimeInterval(1_800), isAllDay: false,
                                                    url: nil, calendarName: "企微日历")
            TestCase.expectNil(weComEvent.calendarColor)
            let merged = WeComCalendarAgendaSnapshot.mergedEvents(
                from: ["primary": [weComEvent]], selected: ["primary"],
                sources: [WeComCalendarSource(id: "primary", title: "企微日历")], now: now)
            TestCase.expectEqual(merged.map(\.title), ["企微周会"])
            TestCase.expectEqual(merged.first?.calendarName, "企微日历")
            let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.weCom: merged],
                                                 activeProviders: [.weCom], now: now)
            let rows = agenda.days.flatMap(\.events)
            TestCase.expectEqual(rows.map(\.title), ["企微周会"])
            TestCase.expectEqual(rows.map(\.sourceProvider), [.weCom])
            TestCase.expectNil(rows.first?.calendarColor)
        }

        TestCase.run("多来源日程展示顺序只看开始时间，不按来源轮流插队") {
            let now = Date(timeIntervalSince1970: 2_000_000_200)
            func event(_ title: String, offset: TimeInterval) -> WorkspaceCalendarEvent {
                WorkspaceCalendarEvent(title: title, start: now.addingTimeInterval(offset),
                                       end: now.addingTimeInterval(offset + 600), isAllDay: false, url: nil)
            }
            let local = [event("本地1", offset: 60), event("本地2", offset: 120), event("本地3", offset: 180)]
            let weCom = event("企微", offset: 240)
            let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.local: local, .weCom: [weCom]],
                                                 activeProviders: [.local, .weCom], now: now)
            let dayEvents = agenda.days[0].events
            TestCase.expectEqual(dayEvents.map(\.title), ["本地1", "本地2", "本地3", "企微"])
            let displayed = agenda.daysForDisplay.flatMap(\.events)
            TestCase.expectEqual(displayed.map(\.title), ["企微", "本地3", "本地2", "本地1"])
            let localOnly = WorkspaceCalendarAgenda(events: local, now: now)
            TestCase.expectEqual(localOnly.daysForDisplay.flatMap(\.events), Array(local.reversed()))
        }

        TestCase.run("未回复的企微邀请参与倒序，已拒绝仍被隐藏") {
            let now = Date(timeIntervalSince1970: 2_000_000_300)
            func event(_ title: String, offset: TimeInterval, status: WorkspaceCalendarEvent.ParticipationStatus? = nil)
                -> WorkspaceCalendarEvent {
                WorkspaceCalendarEvent(title: title, start: now.addingTimeInterval(offset),
                                       end: now.addingTimeInterval(offset + 600), isAllDay: false, url: nil,
                                       participationStatus: status)
            }
            let local = [event("本地1", offset: 60), event("本地2", offset: 120)]
            let invitations = [
                event("已接受", offset: 180, status: .accepted),
                event("未回复邀请", offset: 300, status: .needsAction),
                event("已拒绝", offset: 360, status: .declined)
            ]
            let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.local: local, .weCom: invitations],
                                                 activeProviders: [.local, .weCom], now: now)
            let rows = agenda.days.flatMap(\.events)
            TestCase.expectEqual(rows.map(\.title), ["本地1", "本地2", "已接受", "未回复邀请"])
            let displayed = agenda.daysForDisplay.flatMap(\.events)
            TestCase.expectEqual(displayed.map(\.title), ["未回复邀请", "已接受", "本地2", "本地1"])
        }

        TestCase.run("未提供回复状态的企微日程也按时间倒序展示") {
            let now = Date(timeIntervalSince1970: 2_000_000_250)
            func event(_ title: String, offset: TimeInterval,
                       status: WorkspaceCalendarEvent.ParticipationStatus? = nil) -> WorkspaceCalendarEvent {
                WorkspaceCalendarEvent(title: title, start: now.addingTimeInterval(offset),
                                       end: now.addingTimeInterval(offset + 600), isAllDay: false, url: nil,
                                       participationStatus: status)
            }
            let local = [event("本地1", offset: 60), event("本地2", offset: 120)]
            let invitations = [
                event("已接受", offset: 180, status: .accepted),
                event("未提供状态", offset: 300),
                event("已拒绝", offset: 360, status: .declined)
            ]
            let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.local: local, .weCom: invitations],
                                                 activeProviders: [.local, .weCom], now: now)
            let rows = agenda.days.flatMap(\.events)
            TestCase.expectEqual(rows.map(\.title), ["本地1", "本地2", "已接受", "未提供状态"])
            let displayed = agenda.daysForDisplay.flatMap(\.events)
            TestCase.expectEqual(displayed.map(\.title), ["未提供状态", "已接受", "本地2", "本地1"])
        }

        TestCase.run("企微日程只有明确拒绝才隐藏，未选、待回复、接受、待定都显示") {
            let now = Date(timeIntervalSince1970: 2_000_000_400)
            func event(_ title: String, offset: TimeInterval, status: WorkspaceCalendarEvent.ParticipationStatus?)
                -> WorkspaceCalendarEvent {
                WorkspaceCalendarEvent(title: title, start: now.addingTimeInterval(offset),
                                       end: now.addingTimeInterval(offset + 600), isAllDay: false, url: nil,
                                       participationStatus: status)
            }
            let events = [
                event("未选择", offset: 60, status: nil),
                event("待回复", offset: 120, status: .needsAction),
                event("已接受", offset: 180, status: .accepted),
                event("待定", offset: 240, status: .tentative),
                event("已拒绝", offset: 300, status: .declined)
            ]
            TestCase.expectEqual(events.map(\.isVisibleInWorkspaceAgenda), [true, true, true, true, false])
            let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.weCom: events],
                                                 activeProviders: [.weCom], now: now)
            TestCase.expectEqual(agenda.days.flatMap(\.events).map(\.title),
                                 ["未选择", "待回复", "已接受", "待定"])
        }

        TestCase.run("工作台按开始时间列出未结束的日程，合并完全重复的记录") {
            let now = Date(timeIntervalSinceReferenceDate: 10_000)
            func event(_ title: String, starts: TimeInterval, ends: TimeInterval) -> WorkspaceCalendarEvent {
                WorkspaceCalendarEvent(title: title, start: now.addingTimeInterval(starts),
                                       end: now.addingTimeInterval(ends), isAllDay: false, url: nil)
            }
            let current = event("正在开会", starts: -600, ends: 600)
            let next = event("下一场会", starts: 900, ends: 1_800)
            let later = event("后续安排", starts: 3_000, ends: 3_600)
            let ended = event("已经开完", starts: -1_200, ends: -800)
            let agenda = WorkspaceCalendarEvent.upcoming(in: [later, ended, next, current, next], now: now)
            TestCase.expectEqual(agenda.map(\.title), ["正在开会", "下一场会", "后续安排"])
        }

        TestCase.run("日历日期和日程共用一行，浮层至多展示三条") {
            var preferences = PopupWorkspacePreferences()
            let initial = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false)
            TestCase.expectEqual(preferences.workspaceCardSections.contains(.calendar), false)
            preferences.calendarEnabled = true
            TestCase.expectEqual(Array(preferences.workspaceCardSections.suffix(2)), [.calendar, .quickCapture])
            let enabled = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false)
            TestCase.expectEqual(enabled.cardHeight - initial.cardHeight, 53)
            let one = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false,
                                              calendarEventCount: 1)
            let two = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false,
                                              calendarEventCount: 2)
            let many = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false,
                                               calendarEventCount: 6)
            TestCase.expectEqual(one.cardHeight, enabled.cardHeight)
            TestCase.expectEqual(two.cardHeight - enabled.cardHeight, 36)
            TestCase.expectEqual(many.cardHeight - enabled.cardHeight, 72)
        }
    }
}
