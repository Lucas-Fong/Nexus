import Foundation

public struct WeComCalendarCredential: Codable, Sendable {
    public let account: String
    public let password: String
    public var endpoint: URL { WeComCalendarClient.endpoint }

    public init(account: String, password: String) {
        self.account = account
        self.password = password
    }
}

public enum WeComCalendarError: LocalizedError {
    case credentialsRejected, noCalendars, invalidResponse

    public var errorDescription: String? {
        switch self {
        case .credentialsRejected: "企微日历授权已失效，请检查账号和同步密码。"
        case .noCalendars: "企微账号没有返回可读取的日历。"
        case .invalidResponse: "暂时无法读取企微日历，请重试。"
        }
    }
}

package enum WeComCalendarReplyError: LocalizedError {
    case unavailable, invitationChanged, unconfirmed

    package var errorDescription: String? {
        switch self {
        case .unavailable: "这条邀请暂时无法在 Nexus 回复，请在企业微信里处理。"
        case .invitationChanged: "邀请状态已变化，请刷新日历后再查看。"
        case .unconfirmed: "暂时无法确认企微是否收到回复，请刷新日历核对。"
        }
    }
}

package enum WeComCalendarCreationError: LocalizedError, Equatable {
    case unavailable, checkFailed, rejected, unconfirmed

    package var errorDescription: String? {
        switch self {
        case .unavailable: "该企微日历已不可写，请刷新日历列表并重新选择。"
        case .checkFailed: "无法核实企微日历的创建权限，请检查连接后重试。"
        case .rejected: "企微未接受这条日程，请检查日程内容后重试。"
        case .unconfirmed: "暂时无法确认是否已创建。请先在企业微信核对，避免重复添加。"
        }
    }
}

public struct WeComCalendarSource: Identifiable, Codable, Sendable {
    public let id: String
    public let title: String
    // Older snapshots and CLI list results contain no collection privileges.
    package let allowsEventCreation: Bool?

    public init(id: String, title: String, allowsEventCreation: Bool? = nil) {
        self.id = id
        self.title = title
        self.allowsEventCreation = allowsEventCreation
    }
}

public actor WeComCalendarClient {
    public static let server = "caldav.wecom.work"
    fileprivate static let endpoint = URL(string: "https://\(server)/calendar/")!
    private static let batchSize = 64
    private static let concurrentDownloads = 12
    private struct CalendarResource: Hashable, Sendable {
        var url: URL
        var etag: String?
    }

    private struct CalendarDocuments {
        let inline: [String]
        let resources: [CalendarResource: String]
    }
    private var resourceCache: [String: [CalendarResource: String]] = [:]
    private var cachedAccount: String?

    package typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    private let transport: Transport?

    public init() { transport = nil }
    package init(transport: @escaping Transport) { self.transport = transport }

    private static let collectionProperties = """
    <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
      <d:prop><d:resourcetype/><d:displayname/><d:current-user-privilege-set/>
        <c:supported-calendar-component-set/></d:prop>
    </d:propfind>
    """

    public func calendars(credential: WeComCalendarCredential, checkCreationFor selected: Set<String> = []) async throws -> [WeComCalendarSource] {
        let session = makeSession()
        defer { session.invalidateAndCancel() }

        let principal = try await request(session, credential, url: credential.endpoint, verb: "PROPFIND", depth: "0", body: """
        <d:propfind xmlns:d="DAV:"><d:prop><d:current-user-principal/></d:prop></d:propfind>
        """)
        let principalURL = try resolve(principal, path: "//*[local-name()='current-user-principal']/*[local-name()='href']")
        let home = try await request(session, credential, url: principalURL, verb: "PROPFIND", depth: "0", body: """
        <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:prop><c:calendar-home-set/></d:prop></d:propfind>
        """)
        let homeURL = try resolve(home, path: "//*[local-name()='calendar-home-set']/*[local-name()='href']")
        let (data, response) = try await response(session, credential, url: homeURL, verb: "PROPFIND",
                                                  depth: "1", body: Self.collectionProperties)
        let list: XMLDocument
        if [400, 403, 405, 422, 501].contains(response.statusCode) {
            // Some servers only allow clients to query privileges on individual calendars.
            list = try await request(session, credential, url: homeURL, verb: "PROPFIND", depth: "1", body: """
            <d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:displayname/></d:prop></d:propfind>
            """)
        } else {
            if response.statusCode == 401 { throw WeComCalendarError.credentialsRejected }
            guard (200..<300).contains(response.statusCode) else { throw WeComCalendarError.invalidResponse }
            list = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        }
        let collections = try list.nodes(forXPath: "//*[local-name()='response'][.//*[local-name()='resourcetype']/*[local-name()='calendar']]")
        guard !collections.isEmpty else { throw WeComCalendarError.noCalendars }
        var found = try collections.map { node in
            let url = try resolve(node, path: "./*[local-name()='href']")
            let title = try node.nodes(forXPath: ".//*[local-name()='displayname']").first?.stringValue
            return WeComCalendarSource(id: url.absoluteString, title: title ?? "企业微信日历",
                                       allowsEventCreation: try Self.allowsEventCreation(in: node))
        }
        // Keep the readable directory even if a separate privilege lookup fails.
        await withTaskGroup(of: (Int, Bool?).self) { group in
            for (index, source) in found.enumerated() where source.allowsEventCreation == nil && selected.contains(source.id) {
                guard let url = Self.creationCollection(source.id) else { continue }
                group.addTask {
                    let allowed = try? await self.creationAccess(session, credential, collection: url)
                    return (index, allowed)
                }
            }
            for await (index, allowed) in group {
                let source = found[index]
                found[index] = WeComCalendarSource(id: source.id, title: source.title, allowsEventCreation: allowed)
            }
        }
        try Task.checkCancellation()
        return found
    }

    // DAV:bind grants the right to add a member. write-content on an existing
    // invitation alone does not grant permission to create a new resource.
    package static func allowsEventCreation(in node: XMLNode) throws -> Bool? {
        let dav = "DAV:"
        let calDAV = "urn:ietf:params:xml:ns:caldav"
        // Match each level by namespace and local name, independent of the server's XML prefixes.
        func children(_ parent: XMLNode, _ namespace: String, _ name: String) -> [XMLElement] {
            (parent.children ?? []).compactMap { child in
                guard let element = child as? XMLElement, element.localName == name, element.uri == namespace else { return nil }
                return element
            }
        }
        let properties = children(node, dav, "propstat").flatMap { state -> [XMLElement] in
            let status = children(state, dav, "status").first?.stringValue
            guard status?.split(whereSeparator: \.isWhitespace).dropFirst().first == "200" else { return [] }
            return children(state, dav, "prop")
        }
        let types = properties.flatMap { children($0, dav, "resourcetype") }
        guard types.contains(where: { !children($0, calDAV, "calendar").isEmpty }) else { return nil }
        let componentSets = properties.flatMap { children($0, calDAV, "supported-calendar-component-set") }
        for components in componentSets {
            guard children(components, calDAV, "comp").contains(where: {
                $0.attribute(forName: "name")?.stringValue == "VEVENT"
            }) else { return false }
        }
        let privilegeSets = properties.flatMap { children($0, dav, "current-user-privilege-set") }
        guard !privilegeSets.isEmpty else { return nil }
        return privilegeSets.flatMap { children($0, dav, "privilege") }.contains { privilege in
            ["all", "write", "bind"].contains { !children(privilege, dav, $0).isEmpty }
        }
    }

    private func creationAccess(
        _ session: URLSession, _ credential: WeComCalendarCredential, collection: URL
    ) async throws -> Bool? {
        try Task.checkCancellation()
        let (data, check) = try await response(session, credential, url: collection, verb: "PROPFIND",
                                               depth: "0", body: Self.collectionProperties)
        if check.statusCode == 401 { throw WeComCalendarError.credentialsRejected }
        if [403, 404, 405].contains(check.statusCode) { throw WeComCalendarCreationError.unavailable }
        guard check.statusCode == 207, check.url == collection else { throw WeComCalendarCreationError.checkFailed }
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        let entries = try document.nodes(forXPath: "/*[local-name()='multistatus']/*[local-name()='response']")
        guard entries.count == 1, let entry = entries.first,
              let href = try entry.nodes(forXPath: "./*[local-name()='href']").first?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !href.isEmpty, URL(string: href, relativeTo: collection)?.absoluteURL == collection else {
            throw WeComCalendarCreationError.unavailable
        }
        return try Self.allowsEventCreation(in: entry)
    }

    package func createEvent(
        _ event: WorkspaceCalendarEvent, credential: WeComCalendarCredential, sourceID: String,
        timeZone: TimeZone = .current, stillSelected: @MainActor @Sendable () -> Bool
    ) async throws {
        guard let collection = Self.creationCollection(sourceID), event.end > event.start else {
            throw LocalCalendarCreationError.destinationUnavailable
        }
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        // Recheck this exact collection, even if a recent directory snapshot advertised write access.
        guard try await creationAccess(session, credential, collection: collection) == true else {
            throw WeComCalendarCreationError.unavailable
        }
        let uid = UUID()
        let resource = collection.appendingPathComponent(uid.uuidString + ".ics")
        let payload = event.calDAVCreationPayload(uid: uid, timeZone: timeZone)
        guard await stillSelected() else { throw LocalCalendarCreationError.destinationUnavailable }
        try Task.checkCancellation()
        // A single conditional PUT cannot replace an existing item. A lost response
        // must be resolved against the same resource, never by sending another PUT.
        let result = try? await response(session, credential, url: resource, verb: "PUT", body: payload,
                                         contentType: "text/calendar; charset=utf-8", ifNoneMatch: "*")
        if let reply = result?.1, reply.url == resource {
            switch reply.statusCode {
            case 201: return
            case 401: throw WeComCalendarError.credentialsRejected
            case 403, 404, 405: throw WeComCalendarCreationError.unavailable
            case 400, 409, 413, 415, 422: throw WeComCalendarCreationError.rejected
            default: break
            }
        }
        if let (body, readback) = try? await response(session, credential, url: resource, verb: "GET"),
           readback.url == resource, readback.statusCode == 200, let text = String(data: body, encoding: .utf8),
           WorkspaceCalendarEvent.containsCreatedEvent(in: text, uid: uid) {
            return
        }
        throw WeComCalendarCreationError.unconfirmed
    }

    package static func creationCollection(_ id: String) -> URL? {
        guard let url = URL(string: id), isServiceURL(url), url.query == nil, url.fragment == nil,
              let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
              path.hasPrefix("/"), !path.contains("//") else { return nil }
        let parts = path.split(separator: "/")
        guard !parts.isEmpty, parts.allSatisfy({ part in
            guard let decoded = String(part).removingPercentEncoding else { return false }
            return decoded != "." && decoded != ".." && !decoded.contains("/") && !decoded.contains("\\")
        }) else { return nil }
        return url
    }

    public func events(
        credential: WeComCalendarCredential,
        sourceID: String,
        now: Date = .now,
        calendar: Calendar = .current,
        onFirstDay: (@Sendable ([WorkspaceCalendarEvent]) async -> Void)? = nil
    ) async throws -> [WorkspaceCalendarEvent] {
        guard let url = URL(string: sourceID), Self.isServiceURL(url) else { throw WeComCalendarError.invalidResponse }
        let session = makeSession()
        defer { session.invalidateAndCancel() }

        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 7, to: today) ?? now.addingTimeInterval(7 * 86400)
        // WeCom can omit today's events when the report starts partway through the day.
        // Keep the display filter based on the current time.
        if cachedAccount != credential.account {
            resourceCache.removeAll()
            cachedAccount = credential.account
        }
        var cached = resourceCache[sourceID] ?? [:]
        if let onFirstDay, let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), now < tomorrow, tomorrow < end {
            do {
                let first = try await calendarDocuments(
                    session, credential, calendarURL: url, interval: today..<tomorrow, cached: cached
                )
                try Task.checkCancellation()
                await onFirstDay(Self.decodeEvents(first, in: now..<tomorrow, timeZone: calendar.timeZone,
                                                   attendeeAccount: credential.account))
                cached.merge(first.resources) { _, latest in latest }
            } catch WeComCalendarError.credentialsRejected {
                throw WeComCalendarError.credentialsRejected
            } catch {
                // The full query can still succeed if the preview fails.
            }
            try Task.checkCancellation()
        }
        let documents = try await calendarDocuments(
            session, credential, calendarURL: url, interval: today..<end, cached: cached
        )
        try Task.checkCancellation()
        if cachedAccount == credential.account {
            resourceCache[sourceID] = documents.resources.filter { $0.key.etag != nil }
        }
        return Self.decodeEvents(documents, in: now..<end, timeZone: calendar.timeZone, attendeeAccount: credential.account)
    }

    package func reply(
        to event: WorkspaceCalendarEvent, with choice: WorkspaceCalendarEvent.ParticipationStatus,
        credential: WeComCalendarCredential, sourceID: String, timeZone: TimeZone = .current
    ) async throws {
        guard event.participationStatus == .needsAction, choice != .needsAction,
              let invitation = event.calDAVInvitation, let source = URL(string: sourceID),
              Self.isServiceURL(source), Self.isServiceURL(invitation.resourceURL),
              invitation.resourceURL.pathExtension.lowercased() == "ics",
              let sourcePath = Self.collectionPath(of: source),
              Self.collectionPath(of: invitation.resourceURL.deletingLastPathComponent()) == sourcePath
        else { throw WeComCalendarReplyError.unavailable }
        let url = invitation.resourceURL
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let (_, options) = try await response(session, credential, url: url, verb: "OPTIONS")
        let features = options.value(forHTTPHeaderField: "DAV")?.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        } ?? []
        guard options.url == url, features.contains("calendar-auto-schedule") else { throw WeComCalendarReplyError.unavailable }
        let (data, current) = try await response(session, credential, url: url, verb: "GET")
        guard current.statusCode == 200, current.url == url, let text = String(data: data, encoding: .utf8),
              let etag = current.value(forHTTPHeaderField: "ETag"), etag.hasPrefix("\""), etag.hasSuffix("\"")
        else { throw WeComCalendarReplyError.unavailable }
        let payload = try WorkspaceCalendarEvent.calDAVReplyPayload(
            in: text, for: event, response: choice, attendeeAccount: credential.account, timeZone: timeZone
        )
        let update = try? await response(session, credential, url: url, verb: "PUT", body: payload,
                                         contentType: "text/calendar; charset=utf-8", ifMatch: etag)
        if update?.1.statusCode == 412 { throw WeComCalendarReplyError.invitationChanged }
        if [401, 403, 405].contains(update?.1.statusCode ?? 0) { throw WeComCalendarReplyError.unavailable }
        // A lost write response may still have been applied. Read back without resending the reply.
        for attempt in 0..<2 {
            if attempt != 0 { try await Task.sleep(for: .milliseconds(500)) }
            if let (latest, check) = try? await response(session, credential, url: url, verb: "GET"),
               check.statusCode == 200, check.url == url, let text = String(data: latest, encoding: .utf8),
               WorkspaceCalendarEvent.calDAVReplyStatus(in: text, for: event, attendeeAccount: credential.account,
                                                        timeZone: timeZone) == choice {
                if cachedAccount == credential.account {
                    resourceCache[sourceID] = resourceCache[sourceID]?.filter { $0.key.url != url }
                }
                return
            }
        }
        throw WeComCalendarReplyError.unconfirmed
    }

    private static func collectionPath(of url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func decodeEvents(
        _ documents: CalendarDocuments, in interval: Range<Date>, timeZone: TimeZone, attendeeAccount: String
    ) -> [WorkspaceCalendarEvent] {
        let resources = documents.resources.map { (text: $0.value, resourceURL: Optional($0.key.url)) }
        let inline = documents.inline.map { (text: $0, resourceURL: Optional<URL>.none) }
        let events = WorkspaceCalendarEvent.parseCalDAV(resources + inline, in: interval, timeZone: timeZone,
                                                       attendeeAccount: attendeeAccount)
        return WorkspaceCalendarEvent.upcoming(in: events.filter { $0.start < interval.upperBound }, now: interval.lowerBound)
    }

    private func calendarDocuments(
        _ session: URLSession, _ credential: WeComCalendarCredential, calendarURL url: URL,
        interval: Range<Date>, cached: [CalendarResource: String]
    ) async throws -> CalendarDocuments {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let range = "start=\"\(formatter.string(from: interval.lowerBound))\" end=\"\(formatter.string(from: interval.upperBound))\""
        let query = """
        <c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:prop><d:getetag/><c:calendar-data/></d:prop>
          <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">
            <c:time-range \(range)/>
          </c:comp-filter></c:comp-filter></c:filter>
        </c:calendar-query>
        """
        let document = try await request(session, credential, url: url, verb: "REPORT", depth: "1", body: query)
        let entries = try document.nodes(forXPath: "/*[local-name()='multistatus']/*[local-name()='response']")
        var eventData: [String] = []
        var resources: [CalendarResource] = []
        var inlineResources: [CalendarResource: String] = [:]
        for entry in entries {
            let href = try entry.nodes(forXPath: "./*[local-name()='href']").first?.stringValue
            let resource = href.flatMap { URL(string: $0, relativeTo: url)?.absoluteURL }
                .flatMap { resource -> CalendarResource? in
                    guard resource.pathExtension.lowercased() == "ics", Self.isServiceURL(resource) else { return nil }
                    let etag = (try? entry.nodes(forXPath: ".//*[local-name()='getetag']"))?.first?.stringValue
                    return .init(url: resource, etag: etag.flatMap { $0.isEmpty ? nil : $0 })
                }
            if let data = try entry.nodes(forXPath: ".//*[local-name()='calendar-data']").first?.stringValue,
               !data.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let resource { inlineResources[resource] = data } else { eventData.append(data) }
            } else if let resource {
                resources.append(resource)
            }
        }
        // WeCom's calendar-query can return resource URLs without any calendar-data.
        let resourcesToFetch = resources.filter { $0.etag == nil || cached[$0] == nil }
        var readings = cached
        var missing: [CalendarResource] = []
        var useBatch = resourcesToFetch.count > 1
        for startIndex in stride(from: 0, to: resourcesToFetch.count, by: Self.batchSize) {
            let endIndex = min(startIndex + Self.batchSize, resourcesToFetch.count)
            let batch = resourcesToFetch[startIndex..<endIndex]
            guard useBatch else {
                missing.append(contentsOf: batch)
                continue
            }
            let returned = (try? await calendarDataBatch(session, credential, calendarURL: url, resources: batch)) ?? [:]
            try Task.checkCancellation()
            useBatch = !returned.isEmpty
            for resource in batch {
                if let data = returned[resource.url] {
                    readings[resource] = data
                } else {
                    missing.append(resource)
                }
            }
        }

        if !missing.isEmpty {
            try await withThrowingTaskGroup(of: (CalendarResource, String).self) { group in
                var pending = missing.makeIterator()
                func enqueueNext() {
                    guard let resource = pending.next() else { return }
                    group.addTask {
                        let data = try await self.send(session, credential, url: resource.url, verb: "GET")
                        guard let text = String(data: data, encoding: .utf8), text.contains("BEGIN:VCALENDAR") else {
                            throw WeComCalendarError.invalidResponse
                        }
                        return (resource, text)
                    }
                }
                for _ in 0..<min(Self.concurrentDownloads, missing.count) { enqueueNext() }
                while let (resource, data) = try await group.next() {
                    readings[resource] = data
                    enqueueNext()
                }
            }
        }
        try Task.checkCancellation()
        var requestedReadings = inlineResources
        for resource in resources {
            requestedReadings[resource] = readings[resource]
        }
        return CalendarDocuments(inline: eventData, resources: requestedReadings)
    }

    private func calendarDataBatch(
        _ session: URLSession, _ credential: WeComCalendarCredential,
        calendarURL: URL, resources: ArraySlice<CalendarResource>
    ) async throws -> [URL: String] {
        let requested = Set(resources.map(\.url))
        let hrefs = resources.map { resource in
            let components = URLComponents(url: resource.url, resolvingAgainstBaseURL: false)
            var href = components?.percentEncodedPath ?? resource.url.path
            if let query = components?.percentEncodedQuery { href += "?\(query)" }
            return XMLElement(name: "d:href", stringValue: href).xmlString
        }.joined()
        let body = """
        <c:calendar-multiget xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:prop><d:getetag/><c:calendar-data/></d:prop>
          \(hrefs)
        </c:calendar-multiget>
        """
        // WeCom accepts this report only when Depth is omitted.
        let document = try await request(session, credential, url: calendarURL, verb: "REPORT", depth: nil, body: body)
        let entries = try document.nodes(forXPath: "/*[local-name()='multistatus']/*[local-name()='response']")
        var fetched: [URL: String] = [:]
        for entry in entries {
            guard let href = try entry.nodes(forXPath: "./*[local-name()='href']").first?.stringValue?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                  let url = URL(string: href, relativeTo: calendarURL)?.absoluteURL, requested.contains(url),
                  let text = try entry.nodes(forXPath: ".//*[local-name()='calendar-data']").first?.stringValue,
                  text.contains("BEGIN:VCALENDAR") else { continue }
            fetched[url] = text
        }
        return fetched
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = Self.concurrentDownloads
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: WeComCalendarRedirectPolicy(), delegateQueue: nil)
    }

    private func resolve(_ element: XMLNode, path: String) throws -> URL {
        guard let href = try element.nodes(forXPath: path).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !href.isEmpty, let url = URL(string: href, relativeTo: Self.endpoint)?.absoluteURL,
              Self.isServiceURL(url) else { throw WeComCalendarError.invalidResponse }
        return url
    }

    private func request(
        _ session: URLSession, _ credential: WeComCalendarCredential, url: URL, verb: String, depth: String?, body: String
    ) async throws -> XMLDocument {
        let data = try await send(session, credential, url: url, verb: verb, depth: depth, body: body)
        return try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
    }

    private nonisolated func send(
        _ session: URLSession, _ credential: WeComCalendarCredential, url: URL, verb: String,
        depth: String? = nil, body: String? = nil
    ) async throws -> Data {
        let (data, response) = try await response(session, credential, url: url, verb: verb, depth: depth, body: body)
        if response.statusCode == 401 || response.statusCode == 403 { throw WeComCalendarError.credentialsRejected }
        guard (200..<300).contains(response.statusCode) else { throw WeComCalendarError.invalidResponse }
        return data
    }

    private nonisolated func response(
        _ session: URLSession, _ credential: WeComCalendarCredential, url: URL, verb: String,
        depth: String? = nil, body: String? = nil, contentType: String = "application/xml; charset=utf-8",
        ifMatch: String? = nil, ifNoneMatch: String? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        guard Self.isServiceURL(url) else { throw WeComCalendarError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = verb
        request.setValue(depth, forHTTPHeaderField: "Depth")
        request.setValue(ifMatch, forHTTPHeaderField: "If-Match")
        request.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match")
        if let body {
            request.httpBody = Data(body.utf8)
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        } else {
            request.setValue("text/calendar", forHTTPHeaderField: "Accept")
        }
        let basic = Data("\(credential.account):\(credential.password)".utf8).base64EncodedString()
        request.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        if let transport { return try await transport(request) }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw WeComCalendarError.invalidResponse }
        return (data, response)
    }

    fileprivate static func isServiceURL(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == server && (url.port == nil || url.port == 443)
            && url.user == nil && url.password == nil
    }
}

private final class WeComCalendarRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard task.originalRequest?.httpMethod != "PUT", let url = request.url, WeComCalendarClient.isServiceURL(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
