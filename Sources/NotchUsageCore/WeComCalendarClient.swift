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

public struct WeComCalendarSource: Identifiable, Codable, Sendable {
    public let id: String
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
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

        var texts: [String] { inline + Array(resources.values) }
    }
    private var resourceCache: [CalendarResource: String] = [:]

    public init() {}

    public func calendars(credential: WeComCalendarCredential) async throws -> [WeComCalendarSource] {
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
        let list = try await request(session, credential, url: homeURL, verb: "PROPFIND", depth: "1", body: """
        <d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:displayname/></d:prop></d:propfind>
        """)
        let collections = try list.nodes(forXPath: "//*[local-name()='response'][.//*[local-name()='resourcetype']/*[local-name()='calendar']]")
        guard !collections.isEmpty else { throw WeComCalendarError.noCalendars }
        return try collections.map { node in
            let url = try resolve(node, path: "./*[local-name()='href']")
            let title = try node.nodes(forXPath: ".//*[local-name()='displayname']").first?.stringValue
            return WeComCalendarSource(id: url.absoluteString, title: title ?? "企业微信日历")
        }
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
        var cached = resourceCache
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
        resourceCache = documents.resources.filter { $0.key.etag != nil }
        return Self.decodeEvents(documents, in: now..<end, timeZone: calendar.timeZone, attendeeAccount: credential.account)
    }

    private static func decodeEvents(
        _ documents: CalendarDocuments, in interval: Range<Date>, timeZone: TimeZone, attendeeAccount: String
    ) -> [WorkspaceCalendarEvent] {
        let events = WorkspaceCalendarEvent.parse(documents.texts, in: interval, timeZone: timeZone, attendeeAccount: attendeeAccount)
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
        for entry in entries {
            if let data = try entry.nodes(forXPath: ".//*[local-name()='calendar-data']").first?.stringValue,
               !data.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                eventData.append(data)
            } else if let href = try entry.nodes(forXPath: "./*[local-name()='href']").first?.stringValue,
                      let resource = URL(string: href, relativeTo: url)?.absoluteURL,
                      resource.pathExtension.lowercased() == "ics", Self.isServiceURL(resource) {
                let etag = try entry.nodes(forXPath: ".//*[local-name()='getetag']").first?.stringValue
                resources.append(.init(url: resource, etag: etag.flatMap { $0.isEmpty ? nil : $0 }))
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
        var requestedReadings: [CalendarResource: String] = [:]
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
        guard Self.isServiceURL(url) else { throw WeComCalendarError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = verb
        request.setValue(depth, forHTTPHeaderField: "Depth")
        if let body {
            request.httpBody = Data(body.utf8)
            request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        } else {
            request.setValue("text/calendar", forHTTPHeaderField: "Accept")
        }
        let basic = Data("\(credential.account):\(credential.password)".utf8).base64EncodedString()
        request.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw WeComCalendarError.invalidResponse }
        if response.statusCode == 401 || response.statusCode == 403 { throw WeComCalendarError.credentialsRejected }
        guard (200..<300).contains(response.statusCode) else { throw WeComCalendarError.invalidResponse }
        return data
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
        guard let url = request.url, WeComCalendarClient.isServiceURL(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
