import Foundation
import NotchUsageCore

@MainActor
enum WeComCalendarCreationTests {
    private static let id = "https://caldav.wecom.work/calendars/fixture/work/"
    private static let otherID = "https://caldav.wecom.work/calendars/fixture/other/"
    private static let credential = WeComCalendarCredential(account: "fixture@example.test", password: "fixture")
    private static let connection = UUID()
    private static let writable = WeComCalendarSource(id: id, title: "工作", allowsEventCreation: true)
    private static let noLocal = LocalCalendarDestinations(sourceEnabled: false, hasFullAccess: false,
                                                           selectedIDs: [], sources: [])
    private static var remote: CalendarEventDestinations {
        CalendarEventDestinations(local: noLocal, connection: connection, selectedIDs: [id], sources: [writable])
    }

    static func run() async {
        await TestCase.run("企微日历发现只认成功返回的创建权限，旧缓存、CLI 和只读来源仍可用于同步") {
            let server = CreationDAVServer()
            let client = WeComCalendarClient { try await server.respond(to: $0) }
            let list = try await client.calendars(credential: credential)
            TestCase.expectEqual(list.map(\.id), [id, otherID])
            TestCase.expectEqual(list.map(\.allowsEventCreation), [true, false])
            let requests = await server.requests
            let query = String(decoding: requests.last?.httpBody ?? Data(), as: UTF8.self)
            TestCase.expectEqual(query.contains("current-user-privilege-set"), true)
            TestCase.expectEqual(query.contains("supported-calendar-component-set"), true)
            for (grant, status, component, allowed) in [
                ("all", 200, "VEVENT", true), ("write", 200, "VEVENT", true), ("bind", 200, "VEVENT", true),
                ("write-content", 200, "VEVENT", false), ("read", 200, "VEVENT", false),
                ("bind", 403, "VEVENT", false), ("write", 200, "VTODO", false)
            ] {
                let xml = CreationDAVServer.entry(grant: grant, status: status, component: component)
                let document = try XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever])
                guard let node = document.rootElement() else { throw FixtureError.missingRequest }
                TestCase.expectEqual(try WeComCalendarClient.allowsEventCreation(in: node) == true, allowed)
            }
            let old = try JSONDecoder().decode(WeComCalendarSource.self,
                from: Data(#"{"id":"https://caldav.wecom.work/calendars/fixture/old/","title":"旧缓存"}"#.utf8))
            let cli = WeComCalendarSource(id: "cli-calendar", title: "工作")
            TestCase.expectNil(old.allowsEventCreation)
            TestCase.expectNil(cli.allowsEventCreation)
            let sources = list + [old, cli]
            let selected = Set(sources.map(\.id))
            let destinations = CalendarEventDestinations(local: noLocal, connection: connection,
                                                        selectedIDs: selected, sources: sources)
            TestCase.expectEqual(destinations.choices.map(\.id), [.weCom(connection: connection, sourceID: id)])
            TestCase.expectEqual(CalendarEventDestinations(local: noLocal, connection: connection,
                selectedIDs: [otherID, old.id, cli.id], sources: sources).issue, .weComNotWritable)
        }

        TestCase.run("企微创建权限按命名空间和直接父子关系识别，忽略失败属性和其他命名空间的同名授权") {
            func permission(_ grants: String, components: String = "") throws -> Bool? {
                let xml = """
                <response xmlns="DAV:" xmlns:web="DAV:" xmlns:cal="urn:ietf:params:xml:ns:caldav" xmlns:x="urn:other">
                  <propstat>
                    <prop><resourcetype><cal:calendar/></resourcetype>\(components)</prop>
                    <status>HTTP/1.1 200 OK</status>
                  </propstat>
                  <propstat>
                    <prop><current-user-privilege-set><privilege><all/></privilege></current-user-privilege-set></prop>
                    <status>HTTP/1.1 403 Forbidden</status>
                  </propstat>
                  <web:propstat>
                    <web:prop>\(grants)</web:prop>
                    <web:status>HTTP/2 200 OK</web:status>
                  </web:propstat>
                </response>
                """
                let document = try XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever])
                guard let node = document.rootElement() else { throw FixtureError.missingRequest }
                return try WeComCalendarClient.allowsEventCreation(in: node)
            }
            let writable = """
            <web:current-user-privilege-set>
              <privilege><read/></privilege>
              <web:privilege><bind/></web:privilege>
            </web:current-user-privilege-set>
            """
            TestCase.expectEqual(try permission(writable), true)
            TestCase.expectEqual(try permission(writable, components: """
                <cal:supported-calendar-component-set>
                  <cal:comp name="VTODO"/><cal:comp name="VEVENT"/>
                </cal:supported-calendar-component-set>
                """), true)
            TestCase.expectEqual(try permission(writable, components: """
                <cal:supported-calendar-component-set><x:comp name="VEVENT"/></cal:supported-calendar-component-set>
                """), false)
            TestCase.expectNil(try permission(""))
            TestCase.expectEqual(try permission("""
                <current-user-privilege-set>
                  <privilege><x:write/></privilege>
                  <x:privilege><bind/></x:privilege>
                  <privilege><x:wrapper><all/></x:wrapper></privilege>
                  <privilege><write-content/></privilege>
                </current-user-privilege-set>
                """), false)
        }

        await TestCase.run("列表不允许查询权限时仍返回可读日历，只对已选项单独核实创建权限") {
            let server = CreationDAVServer(.basicDirectory)
            let client = WeComCalendarClient { try await server.respond(to: $0) }
            let list = try await client.calendars(credential: credential, checkCreationFor: [id])
            TestCase.expectEqual(list.map(\.id), [id, otherID])
            TestCase.expectEqual(list.map(\.allowsEventCreation), [true, nil])
            let requests = await server.requests
            TestCase.expectEqual(requests.compactMap { $0.url?.lastPathComponent },
                                 ["calendar", "principal", "fixture", "fixture", "work"])
            TestCase.expectEqual(requests.last?.value(forHTTPHeaderField: "Depth"), "0")
            TestCase.expectEqual(requests.allSatisfy { $0.httpMethod == "PROPFIND" }, true)
        }

        TestCase.run("跨域或含路径跳转的企微标识不可用于写入") {
            for invalid in ["http://caldav.wecom.work/work/", "https://example.test/work/", id + "?target=other",
                            id + "%2E%2E/other/", id + "other%2Fwork/", id + "#other"] {
                TestCase.expectNil(WeComCalendarClient.creationCollection(invalid))
            }
        }

        TestCase.run("同名日历按来源和连接区分，失效的企微目标不会变成本地或新账号的日历") {
            let local = LocalCalendarDestinations(sourceEnabled: true, hasFullAccess: true, selectedIDs: [id], sources: [
                .init(id: id, calendarTitle: "工作", accountTitle: "个人", allowsContentModifications: true)
            ])
            let other = WeComCalendarSource(id: otherID, title: "工作", allowsEventCreation: true)
            let both = CalendarEventDestinations(local: local, connection: connection, selectedIDs: [id, otherID],
                                                 sources: [writable, other])
            TestCase.expectEqual(both.choices.map(\.title), ["本地 · 工作 · 个人", "企微 CalDAV · 工作（1）", "企微 CalDAV · 工作（2）"])
            let draft = LocalCalendarEventDraft(destinations: both)
            draft.title = "项目例会"
            TestCase.expectNil(draft.destination)
            draft.destination = .weCom(connection: connection, sourceID: id)
            TestCase.expectNil(draft.calendarID)
            TestCase.expectNil(draft.validationIssue(in: both))
            for changed in [
                CalendarEventDestinations(local: local),
                CalendarEventDestinations(local: local, connection: connection, selectedIDs: [otherID], sources: [other]),
                CalendarEventDestinations(local: local, connection: UUID(), selectedIDs: [id], sources: [writable]),
                CalendarEventDestinations(local: local, connection: nil, selectedIDs: [id], sources: [writable])
            ] {
                TestCase.expectEqual(draft.validationIssue(in: changed), .destinationUnavailable)
            }
            var writes: [String] = []
            TestCase.expectNil(try? draft.submit(to: local, write: { key, _ in writes.append(key) }, refresh: {}))
            TestCase.expectEqual(writes, [])
            draft.destination = .local(id)
            try draft.submit(to: local, write: { key, _ in writes.append(key) }, refresh: { writes.append("刷新本地") })
            TestCase.expectEqual(writes, [id, "刷新本地"])
        }

        await TestCase.run("仅企微可写时自动选择，按日历原址创建七天范围外的定时日程且只提交一次") {
            let server = CreationDAVServer()
            let client = WeComCalendarClient { try await server.respond(to: $0) }
            let now = try Date("2032-01-01T02:00:00Z", strategy: .iso8601)
            let start = try Date("2032-01-19T03:00:00Z", strategy: .iso8601)
            let draft = LocalCalendarEventDraft(destinations: remote, now: now)
            TestCase.expectEqual(draft.destination, .weCom(connection: connection, sourceID: id))
            draft.moveStart(to: start)
            draft.title = "项目,复盘;讨论\\记录"
            draft.location = "上海,一号会议室"
            draft.notes = String(repeating: "多字节备注", count: 12) + "\r\nEND:VEVENT\nATTENDEE:无效"
            let saved = try await draft.submitToWeCom(to: remote) { token, source, event, zone in
                TestCase.expectEqual(token, connection)
                TestCase.expectEqual(source, id)
                TestCase.expectEqual(draft.state, .saving)
                let nested = try await draft.submitToWeCom(to: remote) { _, _, _, _ in throw FixtureError.unexpectedWrite }
                TestCase.expectEqual(nested, false)
                try await client.createEvent(event, credential: credential, sourceID: source, timeZone: zone) { true }
            }
            TestCase.expectEqual(saved, true)
            TestCase.expectEqual(draft.state, .saved)
            let repeated = try await draft.submitToWeCom(to: remote) { _, _, _, _ in throw FixtureError.unexpectedWrite }
            TestCase.expectEqual(repeated, false)
            let requests = await server.requests
            TestCase.expectEqual(requests.compactMap(\.httpMethod), ["PROPFIND", "PUT"])
            TestCase.expectEqual(requests.first?.url?.absoluteString, id)
            TestCase.expectEqual(requests.first?.value(forHTTPHeaderField: "Depth"), "0")
            guard let put = requests.last, let url = put.url, let body = put.httpBody else { throw FixtureError.missingRequest }
            TestCase.expectEqual(url.absoluteString, id + url.lastPathComponent)
            TestCase.expectEqual(url.pathExtension, "ics")
            TestCase.expectEqual(put.value(forHTTPHeaderField: "If-None-Match"), "*")
            TestCase.expectNil(put.value(forHTTPHeaderField: "If-Match"))
            TestCase.expectEqual(put.value(forHTTPHeaderField: "Content-Type"), "text/calendar; charset=utf-8")
            let text = String(decoding: body, as: UTF8.self)
            TestCase.expectEqual(text.contains("UID:\(url.deletingPathExtension().lastPathComponent)\r\n"), true)
            TestCase.expectEqual(text.contains("DTSTART:20320119T030000Z\r\nDTEND:20320119T040000Z"), true)
            TestCase.expectEqual(text.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 }, true)
            let parsed = WorkspaceCalendarEvent.parse(text)
            TestCase.expectEqual(parsed.count, 1)
            TestCase.expectEqual(parsed.first?.title, draft.title)
            TestCase.expectEqual(parsed.first?.location, draft.location)
            TestCase.expectEqual(parsed.first?.notes, draft.notes.replacingOccurrences(of: "\r\n", with: "\n"))
            TestCase.expectEqual(parsed.first?.attendees, [])
            let range = WorkspaceCalendarAgenda.localQueryRange(now: now)
            TestCase.expectEqual(WorkspaceCalendarEvent.parse([text], in: range).count, 0)
        }

        await TestCase.run("企微跨天全天日程以当地日期写入，结束日期包含最后一天") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let first = calendar.date(from: DateComponents(year: 2032, month: 1, day: 19))!
            let draft = LocalCalendarEventDraft(destinations: remote, now: first, calendar: calendar)
            draft.title = "工作坊"
            draft.isAllDay = true
            draft.end = calendar.date(byAdding: .day, value: 2, to: first)!
            try await draft.submitToWeCom(to: remote) { _, _, event, zone in
                let text = event.calDAVCreationPayload(uid: UUID(), timeZone: zone)
                TestCase.expectEqual(text.contains("DTSTART;VALUE=DATE:20320119\r\nDTEND;VALUE=DATE:20320122"), true)
                TestCase.expectEqual(WorkspaceCalendarEvent.parse(text, timeZone: zone), [event])
            }
        }

        await TestCase.run("写入前核实授权、目标和勾选状态，失败不发 PUT，草稿可重试") {
            for mode in [CreationDAVServer.Mode.expired, .readOnly, .wrongCollection, .deselected] {
                let server = CreationDAVServer(mode)
                let client = WeComCalendarClient { try await server.respond(to: $0) }
                let draft = LocalCalendarEventDraft(destinations: remote)
                draft.title = "保留草稿"
                draft.notes = "尚未写入"
                do {
                    try await draft.submitToWeCom(to: remote) { _, source, event, _ in
                        try await client.createEvent(event, credential: credential, sourceID: source) { mode != .deselected }
                    }
                    throw FixtureError.unexpectedWrite
                } catch WeComCalendarError.credentialsRejected {
                    TestCase.expectEqual(mode, .expired)
                } catch WeComCalendarCreationError.unavailable {
                    TestCase.expectEqual(mode == .readOnly || mode == .wrongCollection, true)
                } catch LocalCalendarCreationError.destinationUnavailable {
                    TestCase.expectEqual(mode, .deselected)
                }
                TestCase.expectEqual(await server.requests.compactMap(\.httpMethod), ["PROPFIND"])
                TestCase.expectEqual(draft.state, .editing)
                TestCase.expectEqual(draft.title, "保留草稿")
                TestCase.expectEqual(draft.notes, "尚未写入")
            }
        }

        await TestCase.run("企微明确拒绝写入时不自动重试，保留草稿供用户修改后再保存") {
            let server = CreationDAVServer(.rejectFirstWrite)
            let client = WeComCalendarClient { try await server.respond(to: $0) }
            let draft = LocalCalendarEventDraft(destinations: remote)
            draft.title = "初稿"
            draft.location = "会议室"
            do {
                try await draft.submitToWeCom(to: remote) { _, source, event, _ in
                    try await client.createEvent(event, credential: credential, sourceID: source) { true }
                }
                throw FixtureError.unexpectedWrite
            } catch WeComCalendarCreationError.rejected {}
            TestCase.expectEqual(draft.state, .editing)
            TestCase.expectEqual(draft.title, "初稿")
            TestCase.expectEqual(draft.location, "会议室")
            TestCase.expectEqual(await server.requests.compactMap(\.httpMethod), ["PROPFIND", "PUT"])
            draft.title = "更新后的标题"
            try await draft.submitToWeCom(to: remote) { _, source, event, _ in
                try await client.createEvent(event, credential: credential, sourceID: source) { true }
            }
            TestCase.expectEqual(draft.state, .saved)
            let requests = await server.requests
            TestCase.expectEqual(requests.compactMap(\.httpMethod), ["PROPFIND", "PUT", "PROPFIND", "PUT"])
            let saved = String(decoding: requests.last?.httpBody ?? Data(), as: UTF8.self)
            TestCase.expectEqual(WorkspaceCalendarEvent.parse(saved).first?.title, "更新后的标题")
        }

        await TestCase.run("企微写入超时只回读原资源，UID 不符时保留草稿并禁止重发") {
            for mode in [CreationDAVServer.Mode.lostResponse, .differentUID] {
                let server = CreationDAVServer(mode)
                let client = WeComCalendarClient { try await server.respond(to: $0) }
                let draft = LocalCalendarEventDraft(destinations: remote)
                draft.title = "超时核对"
                do {
                    try await draft.submitToWeCom(to: remote) { _, source, event, _ in
                        try await client.createEvent(event, credential: credential, sourceID: source) { true }
                    }
                    TestCase.expectEqual(mode, .lostResponse)
                    TestCase.expectEqual(draft.state, .saved)
                } catch WeComCalendarCreationError.unconfirmed {
                    TestCase.expectEqual(mode, .differentUID)
                    TestCase.expectEqual(draft.state, .unconfirmed)
                    TestCase.expectEqual(draft.title, "超时核对")
                }
                let repeated = try await draft.submitToWeCom(to: remote) { _, _, _, _ in throw FixtureError.unexpectedWrite }
                TestCase.expectEqual(repeated, false)
                let requests = await server.requests
                TestCase.expectEqual(requests.compactMap(\.httpMethod), ["PROPFIND", "PUT", "GET"])
                TestCase.expectEqual(requests.last?.url, requests.dropFirst().first?.url)
            }
        }
    }

    private enum FixtureError: Error { case unexpectedWrite, missingRequest }
}

private actor CreationDAVServer {
    enum Mode: Sendable {
        case normal, basicDirectory, expired, readOnly, wrongCollection, deselected, rejectFirstWrite, lostResponse, differentUID
    }
    private let mode: Mode
    private(set) var requests: [URLRequest] = []

    init(_ mode: Mode = .normal) { self.mode = mode }

    static func entry(_ name: String = "work", grant: String = "bind", status: Int = 200, component: String = "VEVENT") -> String {
        """
        <d:response xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:href>/calendars/fixture/\(name)/</d:href>
          <d:propstat><d:prop><d:resourcetype><d:collection/><c:calendar/></d:resourcetype><d:displayname>工作</d:displayname>
            <c:supported-calendar-component-set><c:comp name="\(component)"/></c:supported-calendar-component-set>
          </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
          <d:propstat><d:prop><d:current-user-privilege-set><d:privilege><d:\(grant)/></d:privilege></d:current-user-privilege-set>
          </d:prop><d:status>HTTP/1.1 \(status) Status</d:status></d:propstat>
        </d:response>
        """
    }

    func respond(to request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard let url = request.url else { throw URLError(.badURL) }
        func reply(_ status: Int, _ body: String = "") -> (Data, HTTPURLResponse) {
            (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
        switch request.httpMethod {
        case "PROPFIND":
            if mode == .expired { return reply(401) }
            let xml: String
            switch url.lastPathComponent {
            case "calendar":
                xml = "<d:current-user-principal><d:href>/principal/</d:href></d:current-user-principal>"
            case "principal":
                xml = "<c:calendar-home-set><d:href>/calendars/fixture/</d:href></c:calendar-home-set>"
            case "fixture":
                if mode == .basicDirectory {
                    let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                    if body.contains("current-user-privilege-set") { return reply(403) }
                    xml = Self.entry(status: 404) + Self.entry("other", status: 404)
                } else {
                    xml = Self.entry() + Self.entry("other", grant: "read")
                }
            default:
                xml = Self.entry(mode == .wrongCollection ? "other" : "work", grant: mode == .readOnly ? "read" : "bind")
            }
            return reply(207, "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\(xml)</d:multistatus>")
        case "PUT":
            if mode == .rejectFirstWrite, requests.filter({ $0.httpMethod == "PUT" }).count == 1 { return reply(422) }
            if mode == .lostResponse || mode == .differentUID { throw URLError(.timedOut) }
            return reply(201)
        case "GET":
            let data = requests.first { $0.httpMethod == "PUT" }?.httpBody ?? Data()
            let text = String(decoding: data, as: UTF8.self)
            return reply(200, mode == .differentUID ? text.replacingOccurrences(of: "UID:", with: "UID:other-") : text)
        default:
            throw URLError(.unsupportedURL)
        }
    }
}
