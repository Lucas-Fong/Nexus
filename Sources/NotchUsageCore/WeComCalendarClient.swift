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

        var records: [(text: String, resourceURL: URL?)] {
            resources.map { (text: $0.value, resourceURL: Optional($0.key.url)) }
                + inline.map { (text: $0, resourceURL: Optional<URL>.none) }
        }
    }
    private struct WeekCache {
        let end: Date
        var active: [CalendarResource: String]
        // Only ETags and URLs, never the contents of out-of-window events.
        let outside: Set<CalendarResource>
    }
    private var resourceCache: [String: WeekCache] = [:]
    private var inboxResourceCache: [CalendarResource: String] = [:]
    private var cachedAccount: String?
    private var scheduleInboxURL: URL?
    private var inboxDiscoveryAccount: String?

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
        <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:prop><c:calendar-home-set/><c:schedule-inbox-URL/></d:prop></d:propfind>
        """)
        prepareCache(for: credential.account)
        rememberScheduleInbox(from: home, relativeTo: principalURL)
        // If the combined query omitted this optional property, try a dedicated
        // discovery once before concluding that the server has no scheduling inbox.
        inboxDiscoveryAccount = scheduleInboxURL == nil ? nil : credential.account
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
        includeUnassignedInbox: Bool = true,
        hasCachedInbox: Bool = false,
        previousEvents: [WorkspaceCalendarEvent] = [],
        previousSeries: Set<URL> = [],
        onAgendaPreview: (@Sendable ([WorkspaceCalendarEvent]) async -> Void)? = nil,
        onFirstDay: (@Sendable ([WorkspaceCalendarEvent]) async -> Void)? = nil
    ) async throws -> [WorkspaceCalendarEvent] {
        guard let url = URL(string: sourceID), Self.isServiceURL(url) else { throw WeComCalendarError.invalidResponse }
        let session = makeSession()
        defer { session.invalidateAndCancel() }

        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 7, to: today) ?? now.addingTimeInterval(7 * 86400)
        // WeCom can list by change time (DTSTAMP), even for future meetings.
        // A recent, non-empty listing can still omit older invitations. Read
        // a month of changes, but publish only unexpired instances this week.
        let lookupStart = calendar.date(byAdding: .day, value: -30, to: today) ?? today
        prepareCache(for: credential.account)
        let weekCache = resourceCache[sourceID]
        var cached = weekCache?.active ?? [:]
        let outside = weekCache.flatMap { $0.end == end ? $0.outside : nil } ?? []
        if let onFirstDay, let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), now < tomorrow, tomorrow < end {
            do {
                let first = try await calendarDocuments(
                    session, credential, calendarURL: url, interval: lookupStart..<tomorrow, cached: cached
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
        // An unchanged invitation can age out of the change window before
        // it takes place. Recheck its original resource instead of copying stale
        // events forward. Never follow a cached link outside this calendar.
        let previousURLs = previousSeries.union(previousEvents.compactMap { event -> URL? in
            guard event.end > now || event.calDAVOccurrence?.recurring == true,
                  event.start < end, !event.isFromCalDAVInbox else { return nil }
            return event.calDAVOccurrence?.resourceURL ?? event.calDAVInvitation?.resourceURL
        }).filter { $0.fragment == nil && Self.memberURL($0.absoluteString, in: url) == $0 }
        var calendarDocs = try await calendarDocuments(
            session, credential, calendarURL: url, interval: lookupStart..<end, cached: cached,
            revalidate: previousURLs, outside: outside, previewFrom: now,
            onAgendaPreview: onAgendaPreview, timeZone: calendar.timeZone
        )
        try Task.checkCancellation()
        // Verify an empty weekly listing with shorter, non-overlapping local
        // date ranges before it can replace a previously populated snapshot.
        var incompleteListing = false
        if calendarDocs.resources.isEmpty && calendarDocs.inline.isEmpty {
            let retrySession = makeSession(requestTimeout: 5, resourceTimeout: 8)
            defer { retrySession.invalidateAndCancel() }
            let boundaries = [0, 1, 2, 7].compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            guard boundaries.count == 4 else { throw WeComCalendarError.invalidResponse }
            for (start, finish) in zip(boundaries, boundaries.dropFirst()) {
                try Task.checkCancellation()
                guard let part = try? await calendarDocuments(
                    retrySession, credential, calendarURL: url, interval: start..<finish, cached: cached
                ) else {
                    try Task.checkCancellation()
                    incompleteListing = true
                    continue
                }
                cached.merge(part.resources) { _, latest in latest }
                calendarDocs = CalendarDocuments(
                    inline: calendarDocs.inline + part.inline.filter { !calendarDocs.inline.contains($0) },
                    resources: calendarDocs.resources.merging(part.resources) { _, latest in latest }
                )
                if let onAgendaPreview, finish < end, !part.resources.isEmpty || !part.inline.isEmpty {
                    let visible = Self.decodeEvents(calendarDocs, in: now..<end, timeZone: calendar.timeZone,
                                                    attendeeAccount: credential.account)
                    if visible.contains(where: \.isVisibleInWorkspaceAgenda) { await onAgendaPreview(visible) }
                }
            }
        }
        // Publish the ordinary week before either optional scheduling request.
        // This includes future events even when today's calendar is empty.
        if let onAgendaPreview {
            let week = Self.decodeEvents(calendarDocs, in: now..<end, timeZone: calendar.timeZone,
                                         attendeeAccount: credential.account)
            if week.contains(where: \.isVisibleInWorkspaceAgenda) { await onAgendaPreview(week) }
        }
        let supplementalSession = makeSession(requestTimeout: 5, resourceTimeout: 8)
        defer { supplementalSession.invalidateAndCancel() }
        // Some servers index the original DTSTART instead of each occurrence.
        // Ask for recurring resources separately, limiting returned instances
        // to this week. Raw masters are still expanded locally if necessary.
        let known = Set(calendarDocs.resources.keys.map(\.url))
        do {
            let series = try await calendarDocuments(
                supplementalSession, credential, calendarURL: url, interval: today..<end, cached: cached,
                supplementalSeriesExcluding: known, outside: outside
            )
            calendarDocs = CalendarDocuments(
                inline: calendarDocs.inline + series.inline,
                resources: calendarDocs.resources.merging(series.resources) { current, _ in current }
            )
            if let onAgendaPreview, !series.inline.isEmpty || !series.resources.isEmpty {
                try Task.checkCancellation()
                let week = Self.decodeEvents(calendarDocs, in: now..<end, timeZone: calendar.timeZone,
                                             attendeeAccount: credential.account)
                if week.contains(where: \.isVisibleInWorkspaceAgenda) { await onAgendaPreview(week) }
            }
        } catch {
            try Task.checkCancellation()
            // Do not replace a week containing live series with a partial week
            // after a transient failure. Unsupported expansion remains optional.
            if !(error is UnsupportedSeriesQuery) {
                let missing = previousEvents.filter {
                    $0.end > now && !$0.isFromCalDAVInbox && $0.calDAVOccurrence?.recurring == true
                }
                if !missing.isEmpty {
                    let returned = Self.decodeEvents(calendarDocs, in: now..<end, timeZone: calendar.timeZone,
                                                     attendeeAccount: credential.account)
                    let identities = returned.compactMap(\.calDAVOccurrence)
                    if missing.compactMap(\.calDAVOccurrence).contains(where: { old in
                        !identities.contains { $0.uid == old.uid && $0.originalStart == old.originalStart }
                    }) {
                        throw WeComCalendarError.invalidResponse
                    }
                }
            }
        }
        try Task.checkCancellation()
        if cachedAccount == credential.account {
            let week = Self.decodeEvents(calendarDocs, in: now..<end, timeZone: calendar.timeZone,
                                         attendeeAccount: credential.account)
            let active = Set(week.compactMap { $0.calDAVOccurrence?.resourceURL })
            var excluded = outside
            var retained: [CalendarResource: String] = [:]
            for (key, text) in calendarDocs.resources where key.etag != nil {
                // Refetch overrides even if cancellation or rescheduling removed
                // the occurrence. An expanded response is specific to its range.
                if active.contains(key.url) {
                    if known.contains(key.url) || text.contains("RRULE:") { retained[key] = text }
                } else if known.contains(key.url), !text.contains("RECURRENCE-ID"),
                          !text.contains("RRULE:"), !text.contains("RDATE") {
                    excluded.insert(key)
                }
            }
            resourceCache[sourceID] = WeekCache(end: end, active: retained, outside: excluded)
        }
        var inbox: CalendarDocuments?
        if let inboxURL = await resolvedScheduleInboxURL(supplementalSession, credential, retryMissing: hasCachedInbox) {
            do {
                inbox = try await scheduleInboxDocuments(supplementalSession, credential, inboxURL: inboxURL, calendarURL: url,
                                                         includeUnassigned: includeUnassignedInbox,
                                                         requireComplete: hasCachedInbox)
            } catch {
                // A partial refresh must not replace a complete snapshot. Inbox
                // access errors alone do not invalidate the calendar credentials.
                try Task.checkCancellation()
                if hasCachedInbox || incompleteListing { throw WeComCalendarError.invalidResponse }
                let available = Self.decodeEvents(calendarDocs, in: now..<end, timeZone: calendar.timeZone,
                                                  attendeeAccount: credential.account)
                guard available.contains(where: \.isVisibleInWorkspaceAgenda) else {
                    throw WeComCalendarError.invalidResponse
                }
                return available
            }
        } else if hasCachedInbox {
            throw WeComCalendarError.invalidResponse
        }
        try Task.checkCancellation()
        let result = Self.decodeEvents(calendarDocs, in: now..<end, timeZone: calendar.timeZone,
                                       attendeeAccount: credential.account, inbox: inbox)
        if incompleteListing {
            if let onAgendaPreview, result.contains(where: \.isVisibleInWorkspaceAgenda) {
                await onAgendaPreview(result)
            }
            throw WeComCalendarError.invalidResponse
        }
        return result
    }

    package func reply(
        to event: WorkspaceCalendarEvent, with choice: WorkspaceCalendarEvent.ParticipationStatus,
        credential: WeComCalendarCredential, sourceID: String, timeZone: TimeZone = .current
    ) async throws {
        guard event.participationStatus == .needsAction, choice != .needsAction,
              let invitation = event.calDAVInvitation, let source = URL(string: sourceID),
              Self.isServiceURL(source), Self.isServiceURL(invitation.resourceURL),
              invitation.resourceURL.pathExtension.lowercased() == "ics",
              let sourcePath = Self.collectionPath(of: source)
        else { throw WeComCalendarReplyError.unavailable }
        let url = invitation.resourceURL
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let invitationPath = Self.collectionPath(of: url.deletingLastPathComponent())
        var allowedCollection = invitationPath == sourcePath
        if !allowedCollection, let inboxURL = await resolvedScheduleInboxURL(session, credential) {
            allowedCollection = invitationPath == Self.collectionPath(of: inboxURL)
        }
        guard allowedCollection else {
            throw WeComCalendarReplyError.unavailable
        }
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
                    resourceCache[sourceID]?.active = resourceCache[sourceID]?.active.filter { $0.key.url != url } ?? [:]
                    inboxResourceCache = inboxResourceCache.filter { $0.key.url != url }
                }
                return
            }
        }
        throw WeComCalendarReplyError.unconfirmed
    }

    private func prepareCache(for account: String) {
        guard cachedAccount != account else { return }
        resourceCache.removeAll()
        inboxResourceCache.removeAll()
        scheduleInboxURL = nil
        inboxDiscoveryAccount = nil
        cachedAccount = account
    }

    private func rememberScheduleInbox(from document: XMLDocument, relativeTo baseURL: URL) {
        scheduleInboxURL = nil
        guard let nodes = try? document.nodes(forXPath: "//*[local-name()='schedule-inbox-URL']/*[local-name()='href']"),
              let href = nodes.first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
            !href.isEmpty,
            let url = URL(string: href, relativeTo: baseURL)?.absoluteURL,
            Self.isServiceURL(url) else { return }
        scheduleInboxURL = url
    }

    private func resolvedScheduleInboxURL(
        _ session: URLSession, _ credential: WeComCalendarCredential, retryMissing: Bool = false
    ) async -> URL? {
        prepareCache(for: credential.account)
        if inboxDiscoveryAccount == credential.account, !retryMissing || scheduleInboxURL != nil { return scheduleInboxURL }
        guard let principal = try? await request(session, credential, url: credential.endpoint, verb: "PROPFIND", depth: "0", body: """
            <d:propfind xmlns:d="DAV:"><d:prop><d:current-user-principal/></d:prop></d:propfind>
            """),
            let principalURL = try? resolve(principal, path: "//*[local-name()='current-user-principal']/*[local-name()='href']"),
            let inbox = try? await request(session, credential, url: principalURL, verb: "PROPFIND", depth: "0", body: """
                <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:prop><c:schedule-inbox-URL/></d:prop></d:propfind>
                """)
        else { return nil }
        guard cachedAccount == credential.account else { return nil }
        rememberScheduleInbox(from: inbox, relativeTo: principalURL)
        inboxDiscoveryAccount = credential.account
        return scheduleInboxURL
    }

    private func scheduleInboxDocuments(
        _ session: URLSession, _ credential: WeComCalendarCredential, inboxURL: URL, calendarURL: URL,
        includeUnassigned: Bool, requireComplete: Bool
    ) async throws -> CalendarDocuments? {
        let body = """
        <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:prop><d:getetag/><c:schedule-default-calendar-URL/></d:prop>
        </d:propfind>
        """
        let (data, result) = try await response(session, credential, url: inboxURL, verb: "PROPFIND", depth: "1", body: body)
        let document: XMLDocument
        if [400, 405, 422, 501].contains(result.statusCode) {
            // Older collections may reject the optional default-calendar property.
            document = try await request(session, credential, url: inboxURL, verb: "PROPFIND", depth: "1", body: """
                <d:propfind xmlns:d="DAV:"><d:prop><d:getetag/></d:prop></d:propfind>
                """)
        } else {
            guard (200..<300).contains(result.statusCode) else { throw WeComCalendarError.invalidResponse }
            document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        }
        guard document.rootElement()?.localName == "multistatus", cachedAccount == credential.account else {
            throw WeComCalendarError.invalidResponse
        }
        // The scheduling inbox is account-wide, not a separate copy for each
        // calendar. Honor its advertised destination before fetching messages.
        let defaults = try document.nodes(forXPath: "//*[local-name()='schedule-default-calendar-URL']/*[local-name()='href']")
        if let href = defaults.first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !href.isEmpty {
            guard let destination = URL(string: href, relativeTo: inboxURL)?.absoluteURL, Self.isServiceURL(destination),
                  Self.collectionPath(of: destination) == Self.collectionPath(of: calendarURL) else { return nil }
        } else if !includeUnassigned {
            return nil
        }
        let entries = try document.nodes(forXPath: "/*[local-name()='multistatus']/*[local-name()='response']")
        var resources: [CalendarResource] = []
        for entry in entries {
            guard let href = try entry.nodes(forXPath: "./*[local-name()='href']").first?.stringValue?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                  !href.isEmpty,
                  let url = Self.memberURL(href, in: inboxURL) else { continue }
            let etag = (try? entry.nodes(forXPath: ".//*[local-name()='getetag']"))?.first?.stringValue
            resources.append(.init(url: url, etag: etag.flatMap { $0.isEmpty ? nil : $0 }))
        }
        var readings = inboxResourceCache
        let missing = resources.filter { $0.etag == nil || inboxResourceCache[$0] == nil }
        if !missing.isEmpty {
            try await withThrowingTaskGroup(of: (CalendarResource, String?).self) { group in
                var pending = missing.makeIterator()
                func enqueueNext() {
                    guard let resource = pending.next() else { return }
                    group.addTask {
                        do {
                            let data = try await self.send(session, credential, url: resource.url, verb: "GET")
                            guard let text = String(data: data, encoding: .utf8), text.contains("BEGIN:VCALENDAR"),
                                  text.contains("END:VCALENDAR") else { throw WeComCalendarError.invalidResponse }
                            return (resource, text)
                        } catch {
                            try Task.checkCancellation()
                            // On a first sync, one unreadable message must not
                            // discard other invitations that downloaded correctly.
                            if requireComplete { throw error }
                            return (resource, nil)
                        }
                    }
                }
                for _ in 0..<min(Self.concurrentDownloads, missing.count) { enqueueNext() }
                while let (resource, data) = try await group.next() {
                    readings[resource] = data
                    enqueueNext()
                }
            }
        }
        var requested: [CalendarResource: String] = [:]
        for resource in resources {
            if let data = readings[resource] { requested[resource] = data }
        }
        if !resources.isEmpty && requested.isEmpty { throw WeComCalendarError.invalidResponse }
        if cachedAccount == credential.account {
            inboxResourceCache = requested.filter { $0.key.etag != nil }
        }
        return CalendarDocuments(inline: [], resources: requested)
    }

    // DAV resource names are opaque. A server can return a valid invitation
    // without a .ics suffix. Never GET the collection itself or a sibling.
    private static func memberURL(_ href: String, in collection: URL) -> URL? {
        let base = collection.hasDirectoryPath ? collection : collection.appendingPathComponent("", isDirectory: true)
        guard let url = URL(string: href, relativeTo: base)?.absoluteURL, isServiceURL(url),
              !url.hasDirectoryPath, collectionPath(of: url) != collectionPath(of: collection),
              collectionPath(of: url.deletingLastPathComponent()) == collectionPath(of: collection) else { return nil }
        return url
    }

    // A selected calendar's REPORT may return canonical .ics URLs under a
    // different DAV path. Only use those exact links for reads, never for PUT.
    private static func reportedURL(_ href: String, in collection: URL) -> URL? {
        if let member = memberURL(href, in: collection) { return member }
        guard let url = URL(string: href, relativeTo: collection)?.absoluteURL,
              isServiceURL(url), url.fragment == nil, url.pathExtension.lowercased() == "ics",
              !url.hasDirectoryPath else { return nil }
        return url
    }

    private static func collectionPath(of url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func decodeEvents(
        _ documents: CalendarDocuments, in interval: Range<Date>, timeZone: TimeZone, attendeeAccount: String,
        inbox: CalendarDocuments? = nil
    ) -> [WorkspaceCalendarEvent] {
        let events = WorkspaceCalendarEvent.parseCalDAV(documents.records, in: interval, timeZone: timeZone,
                                                       attendeeAccount: attendeeAccount, inbox: inbox?.records ?? [])
        return WorkspaceCalendarEvent.upcoming(in: events.filter { $0.start < interval.upperBound }, now: interval.lowerBound)
    }

    private struct UnsupportedSeriesQuery: Error {}

    private func calendarDocuments(
        _ session: URLSession, _ credential: WeComCalendarCredential, calendarURL url: URL,
        interval: Range<Date>, cached: [CalendarResource: String],
        supplementalSeriesExcluding known: Set<URL>? = nil, revalidate: Set<URL> = [],
        outside: Set<CalendarResource> = [],
        previewFrom: Date? = nil, onAgendaPreview: (@Sendable ([WorkspaceCalendarEvent]) async -> Void)? = nil,
        timeZone: TimeZone = .current
    ) async throws -> CalendarDocuments {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let range = "start=\"\(formatter.string(from: interval.lowerBound))\" end=\"\(formatter.string(from: interval.upperBound))\""
        let dataRequest = known == nil ? "<c:calendar-data/>" : "<c:calendar-data><c:expand \(range)/></c:calendar-data>"
        let filter = "<c:time-range \(range)/>" + (known == nil ? "" : "<c:prop-filter name=\"RRULE\"/>")
        let query = """
        <c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:prop><d:getetag/>\(dataRequest)</d:prop>
          <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">
            \(filter)
          </c:comp-filter></c:comp-filter></c:filter>
        </c:calendar-query>
        """
        let document: XMLDocument
        if known != nil {
            let (data, reply) = try await response(session, credential, url: url, verb: "REPORT", depth: "1", body: query)
            if [400, 422, 501].contains(reply.statusCode) {
                let rawQuery = query.replacingOccurrences(of: dataRequest, with: "<c:calendar-data/>")
                let (raw, fallback) = try await response(session, credential, url: url, verb: "REPORT", depth: "1", body: rawQuery)
                if [400, 403, 405, 422, 501].contains(fallback.statusCode) { throw UnsupportedSeriesQuery() }
                guard (200..<300).contains(fallback.statusCode) else { throw WeComCalendarError.invalidResponse }
                document = try XMLDocument(data: raw, options: [.nodeLoadExternalEntitiesNever])
            } else {
                if [403, 405].contains(reply.statusCode) { throw UnsupportedSeriesQuery() }
                guard (200..<300).contains(reply.statusCode) else { throw WeComCalendarError.invalidResponse }
                document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
            }
        } else {
            document = try await request(session, credential, url: url, verb: "REPORT", depth: "1", body: query)
        }
        guard document.rootElement()?.localName == "multistatus" else { throw WeComCalendarError.invalidResponse }
        let entries = try document.nodes(forXPath: "/*[local-name()='multistatus']/*[local-name()='response']")
        var eventData: [String] = []
        var resources: [CalendarResource] = []
        var inlineResources: [CalendarResource: String] = [:]
        var unreadableEntry = false
        for entry in entries {
            let href = try entry.nodes(forXPath: "./*[local-name()='href']").first?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let status = try entry.nodes(forXPath: "./*[local-name()='status']").first?.stringValue,
               status.split(whereSeparator: \.isWhitespace).dropFirst().first?.hasPrefix("2") != true {
                unreadableEntry = true
                continue
            }
            let resource = href.flatMap { Self.reportedURL($0, in: url) }
                .flatMap { resource -> CalendarResource? in
                    let etag = (try? entry.nodes(forXPath: ".//*[local-name()='getetag']"))?.first?.stringValue
                    return .init(url: resource, etag: etag.flatMap { $0.isEmpty ? nil : $0 })
                }
            if let resource, known?.contains(resource.url) == true { continue }
            if let data = try entry.nodes(forXPath: ".//*[local-name()='calendar-data']").first?.stringValue,
               !data.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard data.contains("BEGIN:VEVENT"), data.contains("END:VEVENT") else {
                    if let resource { resources.append(resource) } else { unreadableEntry = true }
                    continue
                }
                if known != nil && !data.contains("RRULE:") && !data.contains("RECURRENCE-ID") { continue }
                if let resource { inlineResources[resource] = data } else { eventData.append(data) }
            } else if let resource {
                if outside.contains(resource), !revalidate.contains(resource.url) { continue }
                resources.append(resource)
            } else if known == nil {
                // Never turn an unreadable listing into a successful empty snapshot.
                guard let href, !href.isEmpty, let selfURL = URL(string: href, relativeTo: url)?.absoluteURL,
                      Self.isServiceURL(selfURL), Self.collectionPath(of: selfURL) == Self.collectionPath(of: url)
                else { unreadableEntry = true; continue }
            }
        }
        let unlisted = revalidate.subtracting(resources.map(\.url)).subtracting(inlineResources.keys.map(\.url))
        resources.append(contentsOf: unlisted.map { CalendarResource(url: $0, etag: nil) })
        // WeCom's calendar-query can return resource URLs without any calendar-data.
        let resourcesToFetch = resources.filter { $0.etag == nil || cached[$0] == nil }
        // WeCom may ignore the RRULE filter and list the entire collection.
        // Bound the download before multiget, not just before individual GETs.
        if known != nil && resourcesToFetch.count > Self.batchSize { throw WeComCalendarError.invalidResponse }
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
            var needsFirstResult = onAgendaPreview != nil
            // A slow individual GET must not hold back inline or multiget results.
            if let onAgendaPreview, let previewFrom {
                var ready = inlineResources
                let pending = Set(missing)
                for resource in resources where !pending.contains(resource) {
                    ready[resource] = readings[resource]
                }
                let partial = Self.decodeEvents(CalendarDocuments(inline: eventData, resources: ready),
                                                in: previewFrom..<interval.upperBound, timeZone: timeZone,
                                                attendeeAccount: credential.account)
                try Task.checkCancellation()
                if partial.contains(where: \.isVisibleInWorkspaceAgenda) {
                    await onAgendaPreview(partial)
                    needsFirstResult = false
                }
            }
            try await withThrowingTaskGroup(of: (CalendarResource, String?).self) { group in
                var pending = missing.makeIterator()
                func enqueueNext() {
                    guard let resource = pending.next() else { return }
                    group.addTask {
                        let data: Data
                        if unlisted.contains(resource.url) {
                            let (body, response) = try await self.response(session, credential, url: resource.url, verb: "GET")
                            guard response.url == resource.url else { throw WeComCalendarError.invalidResponse }
                            if [404, 410].contains(response.statusCode) { return (resource, nil) }
                            guard response.statusCode == 200 else { throw WeComCalendarError.invalidResponse }
                            data = body
                        } else {
                            data = try await self.send(session, credential, url: resource.url, verb: "GET")
                        }
                        guard let text = String(data: data, encoding: .utf8), text.contains("BEGIN:VCALENDAR"),
                              text.contains("BEGIN:VEVENT"), text.contains("END:VEVENT") else {
                            throw WeComCalendarError.invalidResponse
                        }
                        return (resource, text)
                    }
                }
                for _ in 0..<min(Self.concurrentDownloads, missing.count) { enqueueNext() }
                while let (resource, data) = try await group.next() {
                    readings[resource] = data
                    enqueueNext()
                    if let data, needsFirstResult, let onAgendaPreview, let previewFrom {
                        let first = Self.decodeEvents(CalendarDocuments(inline: [], resources: [resource: data]),
                                                      in: previewFrom..<interval.upperBound, timeZone: timeZone,
                                                      attendeeAccount: credential.account)
                        if first.contains(where: \.isVisibleInWorkspaceAgenda) {
                            try Task.checkCancellation()
                            await onAgendaPreview(first)
                            needsFirstResult = false
                        }
                    }
                }
            }
        }
        try Task.checkCancellation()
        var requestedReadings = inlineResources
        for resource in resources {
            guard let text = readings[resource] else { continue }
            if known != nil && !text.contains("RRULE:") && !text.contains("RECURRENCE-ID") { continue }
            requestedReadings[resource] = text
        }
        let documents = CalendarDocuments(inline: eventData, resources: requestedReadings)
        if unreadableEntry {
            if let previewFrom, let onAgendaPreview {
                let partial = Self.decodeEvents(documents, in: previewFrom..<interval.upperBound,
                                                timeZone: timeZone, attendeeAccount: credential.account)
                if partial.contains(where: \.isVisibleInWorkspaceAgenda) { await onAgendaPreview(partial) }
            }
            throw WeComCalendarError.invalidResponse
        }
        return documents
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
                  let url = Self.reportedURL(href, in: calendarURL), requested.contains(url),
                  let text = try entry.nodes(forXPath: ".//*[local-name()='calendar-data']").first?.stringValue,
                  text.contains("BEGIN:VCALENDAR"), text.contains("BEGIN:VEVENT"), text.contains("END:VEVENT") else { continue }
            fetched[url] = text
        }
        return fetched
    }

    private func makeSession(requestTimeout: TimeInterval = 20, resourceTimeout: TimeInterval = 30) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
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
