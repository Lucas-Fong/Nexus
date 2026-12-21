import Foundation
import NotchUsageCore

@MainActor
enum WeComCLICalendarTests {
    static func run() async {
        await TestCase.run("企微 CLI 扫码后验证授权，取消授权清除凭据和日程缓存") {
            let (root, client) = try authorizationFixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let qr = QRCodeCapture()
            try await client.authorize { await qr.record($0) }
            TestCase.expectEqual(await qr.wasShown, true)
            guard let identity = client.profileIdentity else { throw CocoaError(.fileNoSuchFile) }
            let store = FileWeComCalendarCredentialStore(applicationSupportRoot: root, connection: .cli)
            try store.saveAgenda([], for: identity, sourceID: "fixture", fetchedAt: .now)
            try store.saveSources([], for: identity, fetchedAt: .now)

            try client.disconnect()
            TestCase.expectNil(client.profileIdentity)
            TestCase.expectNil(try store.loadAgenda(for: identity, sourceID: "fixture"))
            TestCase.expectNil(try store.loadSources(for: identity))
            try client.disconnect()
        }

        await TestCase.run("企微 CLI 取消扫码后终止进程并丢弃临时授权") {
            let (root, client) = try authorizationFixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let qr = QRCodeCapture()
            let task = Task { try await client.authorize { await qr.record($0) } }
            for _ in 0..<100 {
                if await qr.wasShown { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            TestCase.expectEqual(await qr.wasShown, true)
            task.cancel()
            switch await task.result {
            case .success: TestCase.expectEqual("authorized", "cancelled")
            case .failure(let error): TestCase.expectEqual(error is CancellationError, true)
            }
            TestCase.expectNil(client.profileIdentity)
            let directory = root.appendingPathComponent("Nexus")
            let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            TestCase.expectEqual(remaining.filter { $0.hasPrefix(".wecom-authorize-") }, [])
        }

        TestCase.run("企微 CLI 的自动刷新至少间隔 15 分钟，手动刷新可以提前") {
            let lastRequest = Date(timeIntervalSince1970: 1_800_000_000)
            TestCase.expectEqual(WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: nil, now: lastRequest), true)
            TestCase.expectEqual(WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: lastRequest, now: lastRequest + 60), false)
            TestCase.expectEqual(WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: lastRequest, now: lastRequest + 899), false)
            TestCase.expectEqual(WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: lastRequest, now: lastRequest + 900), true)
            TestCase.expectEqual(WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: lastRequest, now: lastRequest + 60, force: true), true)
        }

        TestCase.run("企微 CLI 只保留所选日历本的未结束日程并区分周期场次") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-09T06:00:00Z", strategy: .iso8601)
            let payload = Data(#"""
                {"schedule_list_count":5,"schedule_list":[
                  {"schedule_id":"shared","cal_id":"other","calendar_name":"同名日历","subject":"别的日历","begin_time":"2026-12-10 14:00:00","end_time":"2026-12-10 15:00:00"},
                  {"schedule_id":"past","cal_id":"selected","calendar_name":"同名日历","subject":"已结束","begin_time":"2026-12-09 11:00:00","end_time":"2026-12-09 13:00:00"},
                  {"schedule_id":"repeat","cal_id":"selected","calendar_name":"同名日历","subject":"周会","begin_time":"2026-12-10 15:00:00","end_time":"2026-12-10 17:00:00","meeting_room":{"meeting_room_name":"测试会议室"}},
                  {"schedule_id":"repeat","cal_id":"selected","calendar_name":"同名日历","subject":"周会","begin_time":"2026-12-11T07:00:00Z","end_time":"2026-12-11T09:00:00Z"},
                  {"schedule_id":"today","cal_id":"selected","calendar_name":"同名日历","subject":"进行中","begin_time":"2026-12-09 13:30:00","end_time":"2026-12-09 15:00:00"}
                ]}
                """#.utf8)
            let agenda = try WeComCLICalendarAgenda(data: payload, now: now, calendar: calendar)
            TestCase.expectEqual(agenda.sources.map(\.id).sorted(), ["other", "selected"])
            let events = try agenda.events(sourceID: "selected")
            TestCase.expectEqual(events.map(\.title), ["进行中", "周会", "周会"])
            TestCase.expectEqual(events[1].location, "测试会议室")
            TestCase.expectEqual(calendar.component(.hour, from: events[2].start), 15)
            TestCase.expectEqual(calendar.component(.day, from: events[2].start), 11)
        }

        TestCase.run("企微 CLI 未回复邀请未归属日历时仍随所选日历展示") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-09T06:00:00Z", strategy: .iso8601)
            let payload = Data(#"""
                {"schedule_list_count":4,"schedule_list":[
                  {"schedule_id":"selected","cal_id":"selected","calendar_name":"工作日历","subject":"已选日历会议","begin_time":"2026-12-10 10:00:00","end_time":"2026-12-10 11:00:00"},
                  {"schedule_id":"pending","calendar_name":"工作日历","subject":"未回复邀请","begin_time":"2026-12-10 13:00:00","end_time":"2026-12-10 14:00:00","attendees":[{"name":"我"}]},
                  {"schedule_id":"past","calendar_name":"工作日历","subject":"已结束邀请","begin_time":"2026-12-09 10:00:00","end_time":"2026-12-09 11:00:00"},
                  {"schedule_id":"other","cal_id":"other","calendar_name":"其他日历","subject":"未选日历会议","begin_time":"2026-12-10 15:00:00","end_time":"2026-12-10 16:00:00"}
                ]}
                """#.utf8)
            let agenda = try WeComCLICalendarAgenda(data: payload, now: now, calendar: calendar)
            TestCase.expectEqual(agenda.sources.map(\.id), ["other", "selected"])
            let events = try agenda.events(sourceID: "selected")
            TestCase.expectEqual(events.map(\.title), ["已选日历会议", "未回复邀请"])
            TestCase.expectEqual(events.map(\.participationStatus), [nil, nil])
        }

        TestCase.run("企微 CLI 按本人回复和归属日历筛选，缓存恢复后两场未回复周会仍在之后") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-20T14:36:00Z", strategy: .iso8601)
            let payload = Data(#"""
                {"schedule_list":[
                  {"cal_id":"work","calendar_name":"工作","subject":"接受","begin_time":"2026-12-21 10:00:00","end_time":"2026-12-21 12:00:00","response_status":"ACCEPTED"},
                  {"cal_id":"work","subject":"待定","begin_time":"2026-12-21 13:30:00","end_time":"2026-12-21 17:30:00","attendees":[{"is_self":true,"response_status":"tentative"}]},
                  {"cal_id":"work","subject":"第一场周会","begin_time":"2026-12-22 14:00:00","end_time":"2026-12-22 15:00:00","attendees":[{"is_self":false,"response_status":"DECLINED"},{"is_self":true}]},
                  {"calendar_name":"工作","subject":"第二场周会","begin_time":"2026-12-22 17:00:00","end_time":"2026-12-22 18:00:00","attendees":[{"name":"其他人","response_status":"DECLINED"}]},
                  {"cal_id":"work","subject":"拒绝","begin_time":"2026-12-22 19:00:00","end_time":"2026-12-22 20:00:00","attendees":[{"is_self":true,"response_status":"DECLINED"},{"is_self":false,"response_status":"NEEDS-ACTION"}]},
                  {"cal_id":"work","subject":"取消","status":"CANCELLED","begin_time":"2026-12-22 20:00:00","end_time":"2026-12-22 21:00:00"},
                  {"cal_id":"other","calendar_name":"项目","subject":"未选中","begin_time":"2026-12-22 08:00:00","end_time":"2026-12-22 09:00:00"},
                  {"calendar_name":"项目","subject":"未选中且缺少 ID","begin_time":"2026-12-22 12:00:00","end_time":"2026-12-22 13:00:00"}
                ]}
                """#.utf8)
            let response = try WeComCLICalendarAgenda(data: payload, now: now, calendar: calendar)
            let events = try response.events(sourceID: "work")
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = FileWeComCalendarCredentialStore(applicationSupportRoot: root, connection: .cli)
            try store.saveAgenda(events, for: "fixture", sourceID: "work", fetchedAt: now)
            let restored = try FileWeComCalendarCredentialStore(applicationSupportRoot: root, connection: .cli)
                .loadAgenda(for: "fixture", sourceID: "work")
            let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.weComCLI: restored?.events ?? []],
                                                 activeProviders: [.weComCLI], now: now + 1, calendar: calendar)
            TestCase.expectEqual(agenda.later.map(\.title), ["接受", "待定", "第一场周会", "第二场周会"])
            TestCase.expectEqual(agenda.later.map(\.participationStatus), [.accepted, .tentative, .needsAction, nil])
            let rows = agenda.daysForDisplay.flatMap(\.events)
            TestCase.expectEqual(rows.map(\.title), ["第二场周会", "第一场周会", "待定", "接受"])
        }

        TestCase.run("企微 CLI 本人状态冲突或未知继续显示，明确拒绝、取消和已结束不进入浮层") {
            let now = try Date("2026-12-20T14:36:00Z", strategy: .iso8601)
            let data = Data(#"""
                {"schedule_list":[
                  {"cal_id":"work","subject":"冲突","begin_time":"2026-12-20T15:00:00Z","end_time":"2026-12-20T15:30:00Z","attendees":[{"is_current_user":true,"status":"DECLINED"},{"is_current_user":true,"status":"NEEDS-ACTION"}]},
                  {"cal_id":"work","subject":"未知","begin_time":"2026-12-20T16:00:00Z","end_time":"2026-12-20T16:30:00Z","response_status":"unknown"},
                  {"cal_id":"work","subject":"拒绝","begin_time":"2026-12-20T17:00:00Z","end_time":"2026-12-20T17:30:00Z","response_status":"declined"},
                  {"cal_id":"work","subject":"已取消","is_canceled":true},
                  {"cal_id":"work","subject":"已结束","begin_time":"2026-12-20T13:00:00Z","end_time":"2026-12-20T14:36:00Z"}
                ]}
                """#.utf8)
            let events = try WeComCLICalendarAgenda(data: data, now: now).events(sourceID: "work")
            let agenda = WorkspaceCalendarAgenda(events: events, now: now)
            TestCase.expectEqual(agenda.days.flatMap(\.events).map(\.title), ["冲突", "未知"])
        }

        TestCase.run("企微 CLI 用已保存的日历名称识别未分配邀请，同名日历不跨本匹配") {
            let now = try Date("2026-12-20T14:36:00Z", strategy: .iso8601)
            let data = Data(#"""
                {"schedule_list":[
                  {"calendar_name":"工作","subject":"待回复","begin_time":"2026-12-22T06:00:00Z","end_time":"2026-12-22T07:00:00Z","attendees":[{"is_self":1,"response_status":0},{"is_self":0,"response_status":3}]},
                  {"cal_id":"selected","subject":"接受","begin_time":"2026-12-22T07:00:00Z","end_time":"2026-12-22T08:00:00Z","response_status":2},
                  {"cal_id":"selected","subject":"待定","begin_time":"2026-12-22T08:00:00Z","end_time":"2026-12-22T09:00:00Z","response_status":1},
                  {"cal_id":"selected","subject":"拒绝","begin_time":"2026-12-22T09:00:00Z","end_time":"2026-12-22T10:00:00Z","response_status":3}
                ]}
                """#.utf8)
            let page = try WeComCLICalendarAgenda(data: data, now: now)
            let work = WeComCalendarSource(id: "selected", title: "工作")
            let other = WeComCalendarSource(id: "other", title: "工作")
            let events = try page.events(sourceID: work.id, knownSources: [work])
            TestCase.expectEqual(WorkspaceCalendarAgenda(events: events, now: now).later.map(\.participationStatus),
                                 [.needsAction, .accepted, .tentative])
            let ambiguous = try page.events(sourceID: other.id, knownSources: [work, other])
            TestCase.expectEqual(WorkspaceCalendarAgenda(events: ambiguous, now: now).isEmpty, true)
        }

        TestCase.run("企微 CLI 不把失败、截断或选中日历损坏当成清空日程") {
            let samples = [
                #"{"error":{"code":853004}}"#,
                #"{"schedule_list_count":3,"schedule_list":[]}"#,
                #"{"schedule_list":[{"cal_id":"selected","subject":"有错误的会议","begin_time":"invalid","end_time":"2026-12-11 09:00:00"}]}"#
            ]
            for sample in samples {
                let recovered = try? WeComCLICalendarAgenda(data: Data(sample.utf8)).events(sourceID: "selected")
                TestCase.expectEqual(recovered == nil, true)
            }
            let empty = try WeComCLICalendarAgenda(data: Data(#"{"schedule_list":[],"schedule_list_count":0}"#.utf8))
            TestCase.expectEqual(try empty.events(sourceID: "selected").isEmpty, true)
        }

        TestCase.run("企微 CLI 识别真实返回上限，忽略无效会议链接") {
            let row: [String: Any] = [
                "cal_id": "fixture", "calendar_name": "工作日历", "subject": "会议",
                "begin_time": "2026-12-10 13:30:00", "end_time": "2026-12-10 15:00:00",
                "meeting": ["meeting_link": "https://["]
            ]
            let full = try JSONSerialization.data(withJSONObject: [
                "schedule_list": Array(repeating: row, count: 100), "schedule_list_count": 100
            ])
            let now = try Date("2026-12-09T06:00:00Z", strategy: .iso8601)
            let agenda = try WeComCLICalendarAgenda(data: full, now: now)
            TestCase.expectEqual(agenda.reachedResponseLimit, true)
            TestCase.expectEqual(try agenda.events(sourceID: "fixture").first?.url == nil, true)
        }

        TestCase.run("企微 CLI 只请求今天起的七个日历日") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-09T06:00:00Z", strategy: .iso8601)
            let args = WeComCLICalendarClient.scheduleArguments(now: now, calendar: calendar)
            TestCase.expectEqual(Array(args.prefix(4)), ["calendar", "schedules", "list", "--json"])
            let query = try JSONDecoder().decode([String: String].self, from: Data(args[4].utf8))
            TestCase.expectEqual(query["begin_time"], "2026-12-09 00:00:00")
            TestCase.expectEqual(query["end_time"], "2026-12-15 23:59:59")
        }

        await TestCase.run("企微按变更日期列出资源时，跨零点后仍能看到前几天登记的未回复邀请") {
            let client = WeComCalendarClient { request in
                guard request.httpMethod == "REPORT", let url = request.url,
                      url.absoluteString == CalendarInboxDAVServer.workURL else { throw URLError(.unsupportedURL) }
                let query = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                let batch = query.contains("calendar-multiget")
                var xml = """
                    <d:response><d:href>/calendars/fixture/work/</d:href>
                    <d:propstat><d:prop><c:calendar-data/></d:prop>
                    <d:status>HTTP/1.1 404 Not Found</d:status></d:propstat></d:response>
                    """
                let fixtures = [("ended", "20261219T010000Z"), ("pending", "20261221T020000Z"),
                                ("tuesday", "20261222T040000Z"), ("after", "20261227T160000Z")]
                for (uid, start) in fixtures {
                    let path = "/calendars/fixture/work/\(uid).ics"
                    let changed = uid == "tuesday" ? "20261217T083000Z" : "20261220T040000Z"
                    let lower = query.components(separatedBy: "<c:time-range start=\"").last?.prefix(16) ?? ""
                    guard batch ? query.contains(path) : (query.contains("<c:time-range") && lower <= changed) else { continue }
                    let document = """
                        BEGIN:VCALENDAR
                        BEGIN:VEVENT
                        UID:\(uid)
                        SUMMARY:\(uid)
                        DTSTAMP:\(changed)
                        DTSTART:\(start)
                        ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:owner@example.test
                        END:VEVENT
                        END:VCALENDAR
                        """
                    let data = batch ? "<c:calendar-data>\(document)</c:calendar-data>" : "<d:getetag>v1</d:getetag>"
                    xml += "<d:response><d:href>\(path)</d:href><d:propstat><d:prop>\(data)</d:prop></d:propstat></d:response>"
                }
                let body = "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\(xml)</d:multistatus>"
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 207, httpVersion: nil, headerFields: nil)!)
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-20T16:24:00Z", strategy: .iso8601)
            for time in [now, now + 900] {
                let events = try await client.events(credential: .init(account: "owner@example.test", password: "fixture"),
                                                     sourceID: CalendarInboxDAVServer.workURL, now: time, calendar: calendar)
                TestCase.expectEqual(events.map(\.title), ["pending", "tuesday"])
                TestCase.expectEqual(events.map(\.participationStatus), [.needsAction, .needsAction])
            }
        }

        await TestCase.run("N-018 以最近变更列出的企微日历，12 月 15 日更新的周会在 22 日按时间倒序显示") {
            let sourceID = CalendarInboxDAVServer.workURL
            let account = WeComCalendarCredential(account: "owner@example.test", password: "fixture")
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-21T05:00:00Z", strategy: .iso8601)
            let server: WeComCalendarClient.Transport = { request in
                guard let url = request.url, url.absoluteString == sourceID, request.httpMethod == "REPORT"
                else { throw URLError(.unsupportedURL) }
                let query = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                let lower = query.components(separatedBy: "<c:time-range start=\"").last?.prefix(16) ?? ""
                let batch = query.contains("calendar-multiget")
                // The collection reports hrefs by modification time. A query with
                // expand/RRULE has the same limitation even on a non-empty week.
                let meetings = [
                    ("本周四", "20261220", "20261224T070000Z", "", "NEEDS-ACTION"),
                    ("周二上午", "20261207", "20260623T030000Z", "RRULE:FREQ=WEEKLY;BYDAY=TU", "NEEDS-ACTION"),
                    ("周二下午", "20261215", "20261208T060000Z", "RRULE:FREQ=WEEKLY;BYDAY=TU", "ACCEPTED"),
                    ("周二傍晚", "20261215", "20260721T090000Z", "RRULE:FREQ=WEEKLY;BYDAY=TU", "NEEDS-ACTION"),
                    ("拒绝", "20261214", "20261222T070000Z", "", "DECLINED"),
                    ("已结束", "20261220", "20261221T020000Z", "", "NEEDS-ACTION"),
                    ("下周", "20261215", "20261228T010000Z", "", "NEEDS-ACTION")
                ]
                var entries = ""
                for (index, meeting) in meetings.enumerated() {
                    let path = "/calendars/fixture/work/series-\(index).ics"
                    guard batch ? query.contains(path) : lower <= meeting.1 + "T120000Z" else { continue }
                    let ics = """
                        BEGIN:VCALENDAR
                        BEGIN:VEVENT
                        UID:series-\(index)
                        SUMMARY:\(meeting.0)
                        DTSTAMP:\(meeting.1)T120000Z
                        DTSTART:\(meeting.2)
                        \(meeting.3)
                        ATTENDEE;PARTSTAT=\(meeting.4):mailto:owner@example.test
                        END:VEVENT
                        END:VCALENDAR
                        """
                    let prop = batch ? "<c:calendar-data>\(ics)</c:calendar-data>" : "<d:getetag>1</d:getetag>"
                    entries += "<d:response><d:href>\(path)</d:href><d:propstat><d:prop>\(prop)</d:prop></d:propstat></d:response>"
                }
                let xml = "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\(entries)</d:multistatus>"
                return (Data(xml.utf8), HTTPURLResponse(url: url, statusCode: 207, httpVersion: nil, headerFields: nil)!)
            }
            let client = WeComCalendarClient(transport: server)
            var previous: [WorkspaceCalendarEvent] = []
            for reader in [client, client, WeComCalendarClient(transport: server)] {
                let rows = try await reader.events(credential: account, sourceID: sourceID, now: now,
                                                   calendar: calendar, previousEvents: previous)
                previous = try JSONDecoder().decode([WorkspaceCalendarEvent].self, from: JSONEncoder().encode(rows))
                let display = WorkspaceCalendarAgenda(events: previous, now: now, calendar: calendar).daysForDisplay
                TestCase.expectEqual(display.flatMap(\.events).map(\.title), ["本周四", "周二傍晚", "周二下午", "周二上午"])
                TestCase.expectEqual(display.last?.events.map(\.participationStatus), [.needsAction, .accepted, .needsAction])
                TestCase.expectEqual(previous.count, 5)
            }
        }

        await TestCase.run("周二会后不保留已结束的日程，隔天重启仍能复核较早的周会并显示下周实例") {
            let work = CalendarInboxDAVServer.workURL
            let now = try Date("2027-02-02T07:00:00Z", strategy: .iso8601)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let original = """
                BEGIN:VCALENDAR
                BEGIN:VEVENT
                UID:series
                SUMMARY:周会
                DTSTART:20260721T060000Z
                DTEND:20260721T063000Z
                RRULE:FREQ=WEEKLY;BYDAY=TU
                ATTENDEE:mailto:owner@example.test
                END:VEVENT
                END:VCALENDAR
                """
            let morning = now - 7200
            let rows = WorkspaceCalendarEvent.parseCalDAV([(original, URL(string: work + "series.ics"))],
                in: morning..<now, timeZone: .gmt, attendeeAccount: "owner@example.test")
            let first = WeComCalendarAgendaSnapshot(events: rows, fetchedAt: morning)
            let evening = WeComCalendarAgendaSnapshot(events: [], fetchedAt: now, previous: first, calendar: calendar)
            let saved = try JSONEncoder().encode(evening)
            TestCase.expectEqual(String(decoding: saved, as: UTF8.self).contains("周会"), false)
            let restored = try JSONDecoder().decode(WeComCalendarAgendaSnapshot.self, from: saved)
            let client = WeComCalendarClient { request in
                guard let url = request.url else { throw URLError(.badURL) }
                let body: String
                switch (request.httpMethod, url.absoluteString) {
                case ("REPORT", work): body = #"<d:multistatus xmlns:d="DAV:"/>"#
                case ("GET", work + "series.ics"): body = original
                default: throw URLError(.unsupportedURL)
                }
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let next = now + 86400
            let events = try await client.events(credential: .init(account: "owner@example.test", password: "fixture"),
                                                 sourceID: work, now: next, calendar: calendar,
                                                 previousEvents: restored.events, previousSeries: restored.seriesURLs)
            TestCase.expectEqual(events.map(\.start), [now - 3600 + 7 * 86400])
            let expired = WeComCalendarAgendaSnapshot(events: [], fetchedAt: next, previous: restored, calendar: calendar)
            TestCase.expectEqual(expired.seriesURLs.isEmpty, true)
        }

        await TestCase.run("企微回查跳过本周外未改变的正文，变更版本或跨天后重新核实") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let now = try Date("2026-12-21T07:00:00Z", strategy: .iso8601)
            let source = CalendarInboxDAVServer.workURL
            let credential = WeComCalendarCredential(account: "owner@example.test", password: "fixture")
            let trace = AgendaPreviewTrace()
            let client = WeComCalendarClient { request in
                guard let url = request.url else { throw URLError(.badURL) }
                let query = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                if query.contains("RRULE") || request.httpMethod == "PROPFIND" { throw URLError(.unsupportedURL) }
                let current = await trace.steps
                let response: String
                switch request.httpMethod {
                case "REPORT":
                    let tag = current.contains("改期") ? "2" : "1"
                    response = """
                        <d:multistatus xmlns:d="DAV:">
                        <d:response><d:href>/calendars/fixture/work/series.ics</d:href>
                        <d:propstat><d:prop><d:getetag>\(tag)</d:getetag></d:prop></d:propstat></d:response>
                        <d:response><d:href>/calendars/fixture/work/today.ics</d:href><d:propstat>
                        <d:prop><c:calendar-data xmlns:c="urn:ietf:params:xml:ns:caldav">BEGIN:VCALENDAR
                        BEGIN:VEVENT
                        UID:today
                        SUMMARY:周三
                        DTSTART:20261223T010000Z
                        END:VEVENT
                        END:VCALENDAR</c:calendar-data></d:prop></d:propstat></d:response>
                        </d:multistatus>
                        """
                case "GET":
                    await trace.record("正文")
                    response = """
                        BEGIN:VCALENDAR
                        BEGIN:VEVENT
                        UID:series
                        SUMMARY:新增
                        DTSTART:\(current.contains("改期") ? "20261228T010000Z" : "20261229T010000Z")
                        END:VEVENT
                        END:VCALENDAR
                        """
                default: throw URLError(.unsupportedURL)
                }
                return (Data(response.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            for offset in [0, 30, 60, 86400] {
                if offset == 60 { await trace.record("改期") }
                let rows = try await client.events(credential: credential, sourceID: source,
                                                   now: now + Double(offset), calendar: calendar)
                TestCase.expectEqual(rows.map(\.title), offset == 86400 ? ["周三", "新增"] : ["周三"])
            }
            TestCase.expectEqual(await trace.steps, ["正文", "改期", "正文", "正文"])
        }

        await TestCase.run("企微忽略重复规则过滤返回大目录时不批量下载整个日历") {
            let trace = AgendaPreviewTrace()
            let client = WeComCalendarClient { request in
                guard let url = request.url else { throw URLError(.badURL) }
                let query = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                if query.contains("calendar-multiget") || request.httpMethod == "GET" {
                    await trace.record("下载历史正文")
                    throw URLError(.unsupportedURL)
                }
                guard request.httpMethod == "REPORT" else { throw URLError(.unsupportedURL) }
                let entries = query.contains("RRULE") ? (0..<129).map { i in
                    "<d:response><d:href>/calendars/fixture/work/old-\(i).ics</d:href></d:response>"
                }.joined() : ""
                let xml = "<d:multistatus xmlns:d=\"DAV:\">\(entries)</d:multistatus>"
                return (Data(xml.utf8), HTTPURLResponse(url: url, statusCode: 207, httpVersion: nil, headerFields: nil)!)
            }
            _ = try await client.events(credential: .init(account: "owner@example.test", password: "fixture"),
                                        sourceID: CalendarInboxDAVServer.workURL)
            TestCase.expectEqual(await trace.steps, [])
        }

        await TestCase.run("变更窗口滑过仍未结束的周会，重启后复核原资源并移除已删除的场次") {
            let work = CalendarInboxDAVServer.workURL
            let account = WeComCalendarCredential(account: "owner@example.test", password: "fixture")
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let now = try Date("2026-12-21T00:10:00Z", strategy: .iso8601)
            let first = WeComCalendarClient { request in
                guard let url = request.url, request.httpMethod == "REPORT" else { throw URLError(.unsupportedURL) }
                let entries = ["weekly", "deleted"].map { key in
                    """
                    <d:response><d:href>/calendars/fixture/work/\(key).ics</d:href>
                    <d:propstat><d:prop><c:calendar-data>BEGIN:VCALENDAR
                    BEGIN:VEVENT
                    UID:\(key)
                    SUMMARY:\(key)
                    DTSTART:20261215T030000Z
                    DTEND:20261215T040000Z
                    RRULE:FREQ=WEEKLY;BYDAY=TU
                    END:VEVENT
                    END:VCALENDAR</c:calendar-data></d:prop></d:propstat></d:response>
                    """
                }.joined()
                let xml = "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\(entries)</d:multistatus>"
                return (Data(xml.utf8), HTTPURLResponse(url: url, statusCode: 207, httpVersion: nil, headerFields: nil)!)
            }
            let events = try await first.events(credential: account, sourceID: work, now: now, calendar: calendar)
            TestCase.expectEqual(events.count, 2)
            let previous = try JSONDecoder().decode([WorkspaceCalendarEvent].self, from: JSONEncoder().encode(events))
            let next = WeComCalendarClient { request in
                guard let url = request.url else { throw URLError(.badURL) }
                let code: Int
                let body: String
                switch (request.httpMethod, url.absoluteString) {
                case ("REPORT", work):
                    code = 207
                    body = #"<d:multistatus xmlns:d="DAV:"/>"#
                case ("GET", work + "weekly.ics"):
                    code = 200
                    body = """
                        BEGIN:VCALENDAR
                        BEGIN:VEVENT
                        UID:weekly
                        SUMMARY:周会改期
                        DTSTART:20261222T060000Z
                        DTEND:20261222T070000Z
                        END:VEVENT
                        END:VCALENDAR
                        """
                case ("GET", work + "deleted.ics"):
                    code = 410
                    body = ""
                default: throw URLError(.unsupportedURL)
                }
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
            }
            let updated = try await next.events(credential: account, sourceID: work, now: now + 86400,
                                                calendar: calendar, previousEvents: previous)
            TestCase.expectEqual(updated.map(\.title), ["周会改期"])
        }

        await TestCase.run("CalDAV 普通周查询仅返回周日、周一和周四时，补查两场周二例会并在刷新后保留") {
            let client = WeComCalendarClient { request in
                guard request.httpMethod == "REPORT", let url = request.url,
                      url.absoluteString == CalendarInboxDAVServer.workURL else { throw URLError(.unsupportedURL) }
                let query = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                let supplemental = query.contains("prop-filter name=\"RRULE\"") && query.contains("<c:expand ")
                let entries: [(String, String, String)] = supplemental ? [
                    ("周会甲", "20261201T060000Z", "20261201T070000Z"),
                    ("周会乙", "20261222T090000Z", "20261222T100000Z")
                ] : [
                    ("全天", "20261220", "20261223"),
                    ("周一安排", "20261221T020000Z", "20261221T040000Z"),
                    ("周四安排", "20261224T070000Z", "20261224T080000Z")
                ]
                let xml = entries.enumerated().map { index, entry in
                    let id = "\(supplemental ? "repeat" : "normal")-\(index)"
                    var lines = ["BEGIN:VCALENDAR", "BEGIN:VEVENT", "UID:\(id)", "SUMMARY:\(entry.0)",
                                 "DTSTART:\(entry.1)", "DTEND:\(entry.2)", "ATTENDEE;PARTSTAT=DECLINED:mailto:other@example.test"]
                    if supplemental {
                        if index == 0 {
                            lines += ["RRULE:FREQ=WEEKLY;BYDAY=TU", "ATTENDEE:mailto:owner@example.test"]
                        } else {
                            lines.append("RECURRENCE-ID:20261222T090000Z")
                        }
                    }
                    lines += ["END:VEVENT", "END:VCALENDAR"]
                    return """
                        <d:response><d:href>/calendars/fixture/work/\(id).ics</d:href>
                        <d:propstat><d:prop><c:calendar-data>\(lines.joined(separator: "\n"))</c:calendar-data></d:prop>
                        <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
                        """
                }.joined()
                let body = "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\(xml)</d:multistatus>"
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 207, httpVersion: nil, headerFields: nil)!)
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-20T15:34:00Z", strategy: .iso8601)
            let credential = WeComCalendarCredential(account: "owner@example.test", password: "fixture")
            for time in [now, now + 60] {
                let events = try await client.events(credential: credential, sourceID: CalendarInboxDAVServer.workURL,
                                                     now: time, calendar: calendar)
                let restored = try JSONDecoder().decode([WorkspaceCalendarEvent].self, from: JSONEncoder().encode(events))
                let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.weCom: restored], activeProviders: [.weCom],
                                                     now: time, calendar: calendar)
                TestCase.expectEqual(agenda.days.map { calendar.component(.day, from: $0.date) }, [20, 21, 22, 24])
                let rows = agenda.daysForDisplay.flatMap(\.events)
                TestCase.expectEqual(rows.count, 5)
                let meetings = rows.prefix(3).filter { $0.title.hasPrefix("周会") }
                TestCase.expectEqual(meetings.map { calendar.component(.hour, from: $0.start) }, [17, 14])
                TestCase.expectEqual(meetings.map(\.participationStatus), [nil, .needsAction])
                let failing = WeComCalendarClient { request in
                    guard let url = request.url else { throw URLError(.badURL) }
                    let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                    let status = body.contains("RRULE") ? 503 : 207
                    return (Data(#"<d:multistatus xmlns:d="DAV:"/>"#.utf8),
                            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
                }
                do {
                    _ = try await failing.events(credential: credential, sourceID: CalendarInboxDAVServer.workURL,
                                                 now: time, calendar: calendar, previousEvents: restored)
                    TestCase.expectEqual("覆盖缓存", "应保留周会快照")
                } catch WeComCalendarError.invalidResponse {}
            }
        }

        await TestCase.run("企微周查询为空时按本地日期复查，读取所选日历返回的异路径 ICS，恢复周二两场邀请") {
            let client = WeComCalendarClient { request in
                guard let url = request.url, request.httpMethod == "REPORT",
                      url.absoluteString == CalendarInboxDAVServer.workURL else { throw URLError(.unsupportedURL) }
                let query = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                let tuesday = query.contains("start=\"20261221T160000Z\" end=\"20261222T160000Z\"")
                let batch = query.contains("calendar-multiget")
                var entries = ""
                if tuesday || batch {
                    for hour in ["06", "09"] {
                        let path = "/calendar/objects/series-\(hour).ics"
                        if batch && !query.contains(path) { continue }
                        let invitation = """
                            BEGIN:VCALENDAR
                            BEGIN:VEVENT
                            UID:series-\(hour)
                            SUMMARY:周会\(hour)
                            DTSTART:20261201T\(hour)0000Z
                            DTEND:20261201T\(hour)5900Z
                            RRULE:FREQ=WEEKLY;BYDAY=TU
                            ATTENDEE;PARTSTAT=DECLINED:mailto:other@example.test
                            ATTENDEE:mailto:owner@example.test
                            END:VEVENT
                            END:VCALENDAR
                            """
                        let data = batch ? "<c:calendar-data>\(invitation)</c:calendar-data>" : "<d:getetag>v1</d:getetag>"
                        entries += "<d:response><d:href>\(path)</d:href><d:propstat><d:prop>\(data)</d:prop></d:propstat></d:response>"
                    }
                }
                let xml = "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\(entries)</d:multistatus>"
                return (Data(xml.utf8), HTTPURLResponse(url: url, statusCode: 207, httpVersion: nil, headerFields: nil)!)
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-20T16:24:00Z", strategy: .iso8601)
            var previous: [WorkspaceCalendarEvent] = []
            for time in [now, now + 60] {
                let rows = try await client.events(credential: .init(account: "owner@example.test", password: "fixture"),
                                                   sourceID: CalendarInboxDAVServer.workURL, now: time, calendar: calendar,
                                                   previousEvents: previous)
                previous = try JSONDecoder().decode([WorkspaceCalendarEvent].self, from: JSONEncoder().encode(rows))
                let agenda = WorkspaceCalendarAgenda(eventsByProvider: [.weCom: previous], activeProviders: [.weCom],
                                                     now: time, calendar: calendar)
                TestCase.expectEqual(agenda.later.map { calendar.component(.hour, from: $0.start) }, [14, 17])
                TestCase.expectEqual(agenda.later.map(\.participationStatus), [.needsAction, .needsAction])
                TestCase.expectEqual(agenda.count, 2)
            }
        }

        await TestCase.run("CalDAV 只有无法读取的外站资源时不把失败当成空周") {
            let client = WeComCalendarClient { request in
                guard let url = request.url, url.host == WeComCalendarClient.server else { throw URLError(.badURL) }
                let xml = #"<d:multistatus xmlns:d="DAV:"><d:response><d:href>https://other.example.test/event.ics</d:href></d:response></d:multistatus>"#
                return (Data(xml.utf8), HTTPURLResponse(url: url, statusCode: 207, httpVersion: nil, headerFields: nil)!)
            }
            do {
                _ = try await client.events(credential: .init(account: "owner@example.test", password: "fixture"),
                                            sourceID: CalendarInboxDAVServer.workURL)
                TestCase.expectEqual("同步为空", "应报告读取失败")
            } catch WeComCalendarError.invalidResponse {}
        }

        await TestCase.run("跨午夜旧缓存只剩已结束日程，普通周查询和周会补查分别在下一次请求前可见") {
            let trace = AgendaPreviewTrace()
            let client = WeComCalendarClient { request in
                guard let url = request.url else { throw URLError(.badURL) }
                let query = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                let series = query.contains("RRULE")
                if request.httpMethod == "PROPFIND" {
                    await trace.record("收件箱发现")
                    throw URLError(.timedOut)
                }
                await trace.record(series ? "补查" : "普通查询")
                let uid = series ? "weekly" : "future"
                let fields = series ? "RRULE:FREQ=WEEKLY;BYDAY=TU" : "ATTENDEE:mailto:owner@example.test"
                let start = series ? "20261215T060000Z" : "20261222T020000Z"
                let end = series ? "20261215T070000Z" : "20261222T030000Z"
                let body = """
                    <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
                    <d:response><d:href>/calendars/fixture/work/\(uid).ics</d:href>
                    <d:propstat><d:prop><c:calendar-data>BEGIN:VCALENDAR
                    BEGIN:VEVENT
                    UID:\(uid)
                    SUMMARY:\(uid)
                    DTSTART:\(start)
                    DTEND:\(end)
                    \(fields)
                    END:VEVENT
                    END:VCALENDAR</c:calendar-data></d:prop></d:propstat></d:response></d:multistatus>
                    """
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 207, httpVersion: nil, headerFields: nil)!)
            }
            let now = try Date("2026-12-20T16:15:00Z", strategy: .iso8601)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let past = WorkspaceCalendarEvent(title: "昨天", start: now - 3600, end: now - 900,
                                              isAllDay: false, url: nil)
            let cached = WeComCalendarAgendaSnapshot(events: [past], fetchedAt: now - 1800)
            TestCase.expectEqual(cached.isUsable(at: now), true)
            TestCase.expectEqual(cached.hasVisibleEvents(at: now), false)
            let events = try await client.events(
                credential: .init(account: "owner@example.test", password: "fixture"),
                sourceID: CalendarInboxDAVServer.workURL, now: now, calendar: calendar,
                previousEvents: [past], onAgendaPreview: { rows in
                    await trace.record(rows.map(\.title).joined(separator: ","))
                }
            )
            TestCase.expectEqual(await trace.steps, ["普通查询", "future", "补查", "future,weekly", "收件箱发现"])
            TestCase.expectEqual(events.map(\.title), ["future", "weekly"])
            TestCase.expectEqual(WeComCalendarAgendaSnapshot(events: events, fetchedAt: now).hasVisibleEvents(at: now), true)
        }

        await TestCase.run("企微 CalDAV 未回复邀请从日程收件箱合并展示") {
            let server = CalendarInboxDAVServer()
            let client = WeComCalendarClient { try await server.respond(to: $0) }
            let now = try Date("2032-01-15T00:00:00Z", strategy: .iso8601)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let credential = WeComCalendarCredential(account: "owner@example.test", password: "fixture")
            let events = try await client.events(
                credential: credential, sourceID: CalendarInboxDAVServer.workURL, now: now, calendar: calendar
            )
            TestCase.expectEqual(events.map(\.title), ["已接受会议", "未回复邀请"])
            TestCase.expectEqual(events.first(where: { $0.title == "未回复邀请" })?.participationStatus, .needsAction)
            let agenda = WorkspaceCalendarAgenda(
                eventsByProvider: [.weCom: events], activeProviders: [.weCom], now: now, calendar: calendar
            )
            TestCase.expectEqual(agenda.days.flatMap(\.events).map(\.title), ["已接受会议", "未回复邀请"])
        }

        await TestCase.run("收件箱按默认日历读取无后缀邀请，无 ETag 时重新读取，失败不清空快照") {
            let server = CalendarInboxDAVServer()
            await server.setInboxState(.pending)
            let client = WeComCalendarClient { try await server.respond(to: $0) }
            let now = try Date("2032-01-15T00:00:00Z", strategy: .iso8601)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let credential = WeComCalendarCredential(account: "owner@example.test", password: "fixture")
            let sourceID = CalendarInboxDAVServer.workURL
            let other = try await client.events(credential: credential, sourceID: CalendarInboxDAVServer.otherURL,
                                                now: now, calendar: calendar)
            TestCase.expectEqual(other.isEmpty, true)
            let events = try await client.events(credential: credential, sourceID: sourceID, now: now,
                                                 calendar: calendar, includeUnassignedInbox: false)
            TestCase.expectEqual(events.map(\.title), ["已接受会议", "未回复邀请"])
            let snapshot = WeComCalendarAgendaSnapshot(events: events, fetchedAt: now)
            let restored = try JSONDecoder().decode(WeComCalendarAgendaSnapshot.self, from: JSONEncoder().encode(snapshot))
            let cachedInbox = restored.events.contains(where: \.isFromCalDAVInbox)
            TestCase.expectEqual(cachedInbox, true)
            let sameWeek = try await client.events(credential: credential, sourceID: sourceID, now: now + 5,
                                                   calendar: calendar, hasCachedInbox: cachedInbox)
            TestCase.expectEqual(sameWeek, restored.events)
            await server.setInboxState(.unavailable)
            do {
                _ = try await client.events(credential: credential, sourceID: sourceID, now: now + 10,
                                            calendar: calendar, hasCachedInbox: cachedInbox)
                TestCase.expectEqual("意外覆盖快照", "应报告同步失败")
            } catch WeComCalendarError.invalidResponse {}
            let retained = WeComCalendarAgendaSnapshot.mergedEvents(
                from: [sourceID: restored.events], selected: [sourceID], sources: [], now: now + 10
            )
            TestCase.expectEqual(WorkspaceCalendarAgenda(events: retained, now: now + 10).count, 2)
            await server.setInboxState(.declined)
            let refreshed = try await client.events(credential: credential, sourceID: sourceID, now: now + 20,
                                                    calendar: calendar, hasCachedInbox: cachedInbox)
            TestCase.expectEqual(refreshed.map(\.participationStatus), [.accepted, .declined])
            TestCase.expectEqual(WorkspaceCalendarAgenda(events: refreshed, now: now + 20).count, 1)
        }

        await TestCase.run("首次读收件箱时单条损坏不影响其他邀请，后续刷新不以部分结果覆盖缓存") {
            let server = CalendarInboxDAVServer()
            await server.setInboxState(.partial)
            let client = WeComCalendarClient { try await server.respond(to: $0) }
            let now = try Date("2032-01-15T00:00:00Z", strategy: .iso8601)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let credential = WeComCalendarCredential(account: "owner@example.test", password: "fixture")
            let sourceID = CalendarInboxDAVServer.workURL
            let initial = try await client.events(credential: credential, sourceID: sourceID, now: now, calendar: calendar)
            TestCase.expectEqual(initial.map(\.title), ["已接受会议", "未回复邀请"])
            do {
                _ = try await client.events(credential: credential, sourceID: sourceID, now: now + 10,
                                            calendar: calendar, hasCachedInbox: true)
                TestCase.expectEqual("刷新成功", "应报告同步不完整")
            } catch WeComCalendarError.invalidResponse {}
        }
    }

    private static func authorizationFixture() throws -> (URL, WeComCLICalendarClient) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let binary = root.appendingPathComponent("wecom-cli")
        let script = #"""
            #!/bin/sh
            set -eu
            if [ "$2" = "show" ]; then
                test "$3" = "--status"
                test -f "$WECOM_CLI_CONFIG_DIR/credentials.enc"
                printf 'authorized\n'
                exit
            fi
            test "$*" = "auth init --noninteractive --no-browser --output-qrcode $6"
            test "$PWD" != "$WECOM_CLI_CONFIG_DIR"
            printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==' | /usr/bin/base64 -D > "$6"
            /bin/sleep 1
            printf 'fixture' > "$WECOM_CLI_CONFIG_DIR/credentials.enc"
            """#
        try Data(script.utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        return (root, WeComCLICalendarClient(applicationSupportRoot: root, executableURL: binary))
    }
}

private actor AgendaPreviewTrace {
    private(set) var steps: [String] = []
    func record(_ step: String) { steps.append(step) }
}

private actor QRCodeCapture {
    private(set) var wasShown = false

    func record(_ data: Data) { wasShown = !data.isEmpty }
}

private actor CalendarInboxDAVServer {
    static let workURL = "https://caldav.wecom.work/calendars/fixture/work/"
    static let otherURL = "https://caldav.wecom.work/calendars/fixture/other/"
    enum InboxState: Sendable { case standard, pending, partial, unavailable, declined }
    private var state = InboxState.standard

    func setInboxState(_ newState: InboxState) { state = newState }

    func respond(to request: URLRequest) throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        func reply(_ status: Int, _ body: String = "") -> (Data, HTTPURLResponse) {
            (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        let method = request.httpMethod ?? ""
        let path = url.path.count > 1 && url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
        switch (method, path) {
        case ("PROPFIND", "/calendar"):
            return reply(207, """
                <d:multistatus xmlns:d="DAV:"><d:response><d:href>/calendar/</d:href>
                  <d:propstat><d:prop><d:current-user-principal><d:href>/principal/</d:href></d:current-user-principal></d:prop>
                  <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
                </d:response></d:multistatus>
                """)
        case ("PROPFIND", "/principal"):
            return reply(207, """
                <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
                  <d:response><d:href>/principal/</d:href>
                    <d:propstat><d:prop><c:schedule-inbox-URL><d:href>/calendars/fixture/inbox/</d:href></c:schedule-inbox-URL></d:prop>
                    <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
                  </d:response>
                </d:multistatus>
                """)
        case ("REPORT", "/calendars/fixture/other"):
            return reply(207, #"<d:multistatus xmlns:d="DAV:"/>"#)
        case ("REPORT", "/calendars/fixture/work"):
            return reply(207, """
                <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
                  <d:response><d:href>/calendars/fixture/work/accepted.ics</d:href>
                    <d:propstat><d:prop><c:calendar-data>\(Self.acceptedICS)</c:calendar-data></d:prop>
                    <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
                  </d:response>
                </d:multistatus>
                """)
        case ("PROPFIND", "/calendars/fixture/inbox"):
            if state == .unavailable { return reply(503) }
            if state != .standard {
                let broken = state == .partial ? "<d:response><d:href>/calendars/fixture/inbox/broken</d:href></d:response>" : ""
                return reply(207, """
                    <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
                      <d:response><d:href>/calendars/fixture/inbox/</d:href>
                        <d:propstat><d:prop><c:schedule-default-calendar-URL>
                          <d:href>/calendars/fixture/work/</d:href>
                        </c:schedule-default-calendar-URL></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
                      </d:response>
                      <d:response><d:href>/calendars/fixture/inbox/invitation</d:href></d:response>
                      \(broken)
                    </d:multistatus>
                    """)
            }
            return reply(207, """
                <d:multistatus xmlns:d="DAV:"><d:response><d:href>/calendars/fixture/inbox/pending.ics</d:href>
                  <d:propstat><d:prop><d:getetag>"pending-1"</d:getetag></d:prop>
                  <d:status>HTTP/1.1 200 OK</d:status></d:propstat>
                </d:response></d:multistatus>
                """)
        case ("GET", "/calendars/fixture/inbox/pending.ics"):
            return reply(200, Self.pendingICS)
        case ("GET", "/calendars/fixture/inbox/invitation"):
            let response = state == .declined ? "DECLINED" : "NEEDS-ACTION"
            return reply(200, Self.pendingICS.replacingOccurrences(of: "NEEDS-ACTION", with: response))
        case ("GET", "/calendars/fixture/inbox/broken"):
            return reply(200, "invalid")
        default:
            throw URLError(.unsupportedURL)
        }
    }

    private static let acceptedICS = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:accepted-1
        SUMMARY:已接受会议
        DTSTART:20320115T010000Z
        DTEND:20320115T020000Z
        ORGANIZER:mailto:host@example.test
        ATTENDEE;PARTSTAT=ACCEPTED:mailto:owner@example.test
        END:VEVENT
        END:VCALENDAR
        """

    private static let pendingICS = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:pending-1
        SUMMARY:未回复邀请
        DTSTART:20320115T030000Z
        DTEND:20320115T040000Z
        ORGANIZER:mailto:host@example.test
        ATTENDEE;PARTSTAT=NEEDS-ACTION:mailto:owner@example.test
        END:VEVENT
        END:VCALENDAR
        """
}
