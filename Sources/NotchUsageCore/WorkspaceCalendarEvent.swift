import Foundation

/// A calendar's display color, kept as plain RGBA so it can travel through the existing
/// Codable/Hashable event model without depending on EventKit or SwiftUI.
public struct CalendarColor: Hashable, Codable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        func clamp(_ value: Double) -> Double {
            guard value.isFinite else { return 0 }
            return min(1, max(0, value))
        }
        self.red = clamp(red)
        self.green = clamp(green)
        self.blue = clamp(blue)
        self.alpha = clamp(alpha)
    }

    /// Eight-digit RRGGBBAA form; alpha is retained because system calendars can be translucent.
    public var hex: String {
        let digits = Array("0123456789ABCDEF")
        func byte(_ value: Double) -> String {
            let component = Int((value * 255).rounded())
            return String([digits[component >> 4], digits[component & 0xF]])
        }
        return byte(red) + byte(green) + byte(blue) + byte(alpha)
    }

    public static func parse(hex: String?) -> CalendarColor? {
        guard let hex else { return nil }
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        let digits: String
        switch cleaned.count {
        case 6: digits = cleaned + "FF"
        case 8: digits = cleaned
        default: return nil
        }
        var components: [Double] = []
        var index = digits.startIndex
        while index < digits.endIndex {
            let end = digits.index(index, offsetBy: 2)
            guard let byte = UInt8(String(digits[index..<end]), radix: 16) else { return nil }
            components.append(Double(byte) / 255)
            index = end
        }
        return CalendarColor(red: components[0], green: components[1], blue: components[2], alpha: components[3])
    }
}

public enum WorkspaceCalendarProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case local
    case weCom
    case weComCLI

    public var id: Self { self }

    public var title: String {
        switch self {
        case .local: "macOS 本地日历"
        case .weCom: "企业微信"
        case .weComCLI: "企微 CLI"
        }
    }

    package var settingsTitle: String { self == .weCom ? "企微 CalDAV" : title }
}

public struct WorkspaceCalendarAgenda: Sendable {
    package static func localQueryRange(now: Date = .now, calendar: Calendar = .current) -> Range<Date> {
        let day = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 7, to: day) ?? day.addingTimeInterval(7 * 86_400)
        return day..<end
    }

    public struct Day: Identifiable, Sendable {
        public let date: Date
        public let isToday: Bool
        public let events: [WorkspaceCalendarEvent]

        public var id: Date { date }
    }

    public let days: [Day]

    public var today: [WorkspaceCalendarEvent] { days.first(where: \.isToday)?.events ?? [] }
    public var later: [WorkspaceCalendarEvent] { days.filter { !$0.isToday }.flatMap(\.events) }
    public var count: Int { days.reduce(0) { $0 + $1.events.count } }
    public var isEmpty: Bool { days.isEmpty }

    /// The three-row viewport is shared by all dates. Reserve room for outstanding
    /// invitations across the week, retaining the remaining rows for scrolling.
    package func daysForDisplay(visibleRows: Int) -> [Day] {
        guard visibleRows > 0, count > visibleRows else { return days }
        let orderedDays = days.map { day in
            Day(date: day.date, isToday: day.isToday,
                events: WorkspaceCalendarEvent.balancedForDisplay(day.events, visibleRows: visibleRows))
        }
        let rows = orderedDays.flatMap(\.events)
        // An explicit invitation takes precedence over ordinary WeCom entries
        // with no response information at all. Keep the existing order on ties.
        let prioritized = rows.sorted { $0.displayPriority > $1.displayPriority }
        var represented = Set<WorkspaceCalendarProvider?>()
        var first = Set<WorkspaceCalendarEvent>()
        for event in prioritized where event.displayPriority > 0 {
            if represented.insert(event.sourceProvider).inserted { first.insert(event) }
            if first.count == visibleRows { break }
        }
        for event in prioritized {
            if first.count == visibleRows { break }
            first.insert(event)
        }
        guard !rows.prefix(visibleRows).allSatisfy(first.contains) else { return orderedDays }
        var result: [Day] = []
        for inFirstRows in [true, false] {
            for day in orderedDays {
                let events = day.events.filter { first.contains($0) == inFirstRows }
                guard !events.isEmpty else { continue }
                if let last = result.last, last.date == day.date {
                    result[result.count - 1] = Day(date: day.date, isToday: day.isToday, events: last.events + events)
                } else {
                    result.append(Day(date: day.date, isToday: day.isToday, events: events))
                }
            }
        }
        return result
    }

    public init(events: [WorkspaceCalendarEvent], now: Date = .now, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let upcoming = WorkspaceCalendarEvent.upcoming(in: events, now: now)
            .filter(\.isVisibleInWorkspaceAgenda)
        let grouped = Dictionary(grouping: upcoming) { event in
            // A meeting that began earlier still belongs to today while it is in progress.
            calendar.startOfDay(for: max(event.start, now))
        }
        days = grouped.sorted { $0.key < $1.key }.map { date, events in
            Day(date: date, isToday: date == today, events: events)
        }
    }

    package init(
        eventsByProvider: [WorkspaceCalendarProvider: [WorkspaceCalendarEvent]], activeProviders: Set<WorkspaceCalendarProvider>,
        now: Date = .now, calendar: Calendar = .current
    ) {
        let combined = activeProviders.flatMap { provider in
            (eventsByProvider[provider] ?? []).map { event in
                var sourcedEvent = event
                sourcedEvent.sourceProvider = provider
                return sourcedEvent
            }
        }
        self.init(events: combined, now: now, calendar: calendar)
    }
}

public struct WorkspaceCalendarEvent: Hashable, Codable, Sendable {
    public enum ParticipationStatus: String, Codable, Sendable {
        case needsAction = "NEEDS-ACTION"
        case accepted = "ACCEPTED"
        case tentative = "TENTATIVE"
        case declined = "DECLINED"
    }

    package struct CalDAVInvitation: Hashable, Codable, Sendable {
        let resourceURL: URL
        let uid: String
        let recurrenceID: String?
    }

    // Identification for display is independent of permission to reply. A
    // recurring master or an invitation without our ATTENDEE can still be synced.
    struct CalDAVOccurrence: Hashable, Codable, Sendable {
        let uid: String
        let originalStart: Date
        let fromInbox: Bool
        let recurring: Bool?
        let resourceURL: URL?
    }

    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let url: URL?
    public let location: String?
    public let notes: String?
    public package(set) var calendarName: String?
    public let calendarItemID: String?
    public let calendarColor: CalendarColor?
    public let attendees: [String]
    public package(set) var participationStatus: ParticipationStatus?
    package private(set) var calDAVInvitation: CalDAVInvitation?
    private(set) var calDAVOccurrence: CalDAVOccurrence?
    package var isFromCalDAVInbox: Bool { calDAVOccurrence?.fromInbox == true }
    package var calDAVSourceID: String?
    package var sourceProvider: WorkspaceCalendarProvider?

    public init(
        title: String, start: Date, end: Date, isAllDay: Bool, url: URL?,
        location: String? = nil, notes: String? = nil, calendarName: String? = nil, calendarItemID: String? = nil,
        attendees: [String] = [], participationStatus: ParticipationStatus? = nil, calendarColor: CalendarColor? = nil
    ) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = name.isEmpty ? "未命名日程" : name
        self.start = start
        self.end = max(start, end)
        self.isAllDay = isAllDay
        self.url = url.flatMap { $0.scheme == "https" && $0.host != nil ? $0 : nil }
        self.location = Self.nonempty(location)
        self.notes = Self.nonempty(notes)
        self.calendarName = Self.nonempty(calendarName)
        self.calendarItemID = Self.nonempty(calendarItemID)
        self.calendarColor = calendarColor
        var seen = Set<String>()
        self.attendees = attendees.compactMap(Self.nonempty).filter { seen.insert($0).inserted }
        self.participationStatus = participationStatus
    }

    public static func attendeeDisplayName(name: String?, address: URL?) -> String? {
        if let name = nonempty(name) { return name }
        guard let address, address.scheme?.lowercased() == "mailto",
              let email = URLComponents(url: address, resolvingAgainstBaseURL: false)?.path,
              email.contains("@"), email.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        return email
    }

    public static func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        if lhs.end != rhs.end { return lhs.end < rhs.end }
        if lhs.title != rhs.title { return lhs.title < rhs.title }
        return (lhs.calendarName ?? "", lhs.sourceProvider?.rawValue ?? "", lhs.calDAVSourceID ?? "")
            < (rhs.calendarName ?? "", rhs.sourceProvider?.rawValue ?? "", rhs.calDAVSourceID ?? "")
    }

    /// Only a definite decline from the user hides an event. A missing, empty,
    /// unrecognised or conflicting response stays visible as pending.
    public var isVisibleInWorkspaceAgenda: Bool {
        participationStatus != .declined
    }

    public static func next(in events: [Self], now: Date = .now) -> Self? {
        let remaining = events.filter { $0.end > now || $0.start >= now }
        return remaining.filter { !$0.isAllDay }.min(by: ordered) ?? remaining.min(by: ordered)
    }

    public static func upcoming(in events: [Self], now: Date = .now) -> [Self] {
        Set(events.filter { $0.end > now || $0.start >= now }).sorted(by: ordered)
    }

    /// Spread providers across the first visible rows: a busy local calendar must not
    /// push another enabled provider entirely below the popup's scroll viewport.
    /// Within each provider, keep pending invitations first, then order by time.
    public static func balancedForDisplay(_ events: [Self], visibleRows: Int) -> [Self] {
        guard visibleRows > 0, events.count > visibleRows else { return events }
        var buckets: [WorkspaceCalendarProvider?: [Self]] = [:]
        for event in events { buckets[event.sourceProvider, default: []].append(event) }
        // An invitation the user has not answered yet must stay reachable near the top
        // instead of being buried under later rows once the viewport scrolls.
        for key in buckets.keys {
            buckets[key]?.sort { lhs, rhs in
                if lhs.displayPriority != rhs.displayPriority { return lhs.displayPriority > rhs.displayPriority }
                return ordered(lhs, rhs)
            }
        }
        guard buckets.count > 1 else {
            return buckets.values.first ?? events
        }
        let keys = buckets.keys.sorted { ($0?.rawValue ?? "") < ($1?.rawValue ?? "") }
        var result: [Self] = []
        while result.count < events.count {
            var added = false
            for key in keys {
                guard var bucket = buckets[key], !bucket.isEmpty else { continue }
                result.append(bucket.removeFirst())
                buckets[key] = bucket
                added = true
            }
            if !added { break }
        }
        return result
    }

    fileprivate var displayPriority: Int {
        if participationStatus == .needsAction { return isAllDay ? 3 : 5 }
        // WeCom can omit the user's attendee response entirely until they reply.
        guard participationStatus == nil, sourceProvider == .weCom || sourceProvider == .weComCLI else { return 0 }
        if !isAllDay, isFromCalDAVInbox || calDAVOccurrence?.recurring == true { return 4 }
        if isAllDay { return 1 }
        return attendees.isEmpty ? 2 : 3
    }

    // Color is derived display data from EventKit. Keep persistence and equality
    // identical to the pre-color model so cached WeCom snapshots and dedup are unaffected.
    private enum CodingKeys: String, CodingKey {
        case title, start, end, isAllDay, url, location, notes, calendarName, calendarItemID
        case attendees, participationStatus, calDAVInvitation, calDAVOccurrence, calDAVSourceID, sourceProvider
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let participationStatus = try values.decodeIfPresent(String.self, forKey: .participationStatus)
            .map { Self.normalizedParticipationStatus($0) }
        self.init(
            title: try values.decode(String.self, forKey: .title),
            start: try values.decode(Date.self, forKey: .start),
            end: try values.decode(Date.self, forKey: .end),
            isAllDay: try values.decode(Bool.self, forKey: .isAllDay),
            url: try values.decodeIfPresent(URL.self, forKey: .url),
            location: try values.decodeIfPresent(String.self, forKey: .location),
            notes: try values.decodeIfPresent(String.self, forKey: .notes),
            calendarName: try values.decodeIfPresent(String.self, forKey: .calendarName),
            calendarItemID: try values.decodeIfPresent(String.self, forKey: .calendarItemID),
            attendees: try values.decodeIfPresent([String].self, forKey: .attendees) ?? [],
            participationStatus: participationStatus
        )
        calDAVInvitation = try values.decodeIfPresent(CalDAVInvitation.self, forKey: .calDAVInvitation)
        calDAVOccurrence = try values.decodeIfPresent(CalDAVOccurrence.self, forKey: .calDAVOccurrence)
        calDAVSourceID = try values.decodeIfPresent(String.self, forKey: .calDAVSourceID)
        sourceProvider = try values.decodeIfPresent(WorkspaceCalendarProvider.self, forKey: .sourceProvider)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encode(start, forKey: .start)
        try container.encode(end, forKey: .end)
        try container.encode(isAllDay, forKey: .isAllDay)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encodeIfPresent(location, forKey: .location)
        try container.encodeIfPresent(notes, forKey: .notes)
        try container.encodeIfPresent(calendarName, forKey: .calendarName)
        try container.encodeIfPresent(calendarItemID, forKey: .calendarItemID)
        try container.encode(attendees, forKey: .attendees)
        try container.encodeIfPresent(participationStatus, forKey: .participationStatus)
        try container.encodeIfPresent(calDAVInvitation, forKey: .calDAVInvitation)
        try container.encodeIfPresent(calDAVOccurrence, forKey: .calDAVOccurrence)
        try container.encodeIfPresent(calDAVSourceID, forKey: .calDAVSourceID)
        try container.encodeIfPresent(sourceProvider, forKey: .sourceProvider)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title && lhs.start == rhs.start && lhs.end == rhs.end
            && lhs.isAllDay == rhs.isAllDay && lhs.url == rhs.url
            && lhs.location == rhs.location && lhs.notes == rhs.notes
            && lhs.calendarName == rhs.calendarName && lhs.calendarItemID == rhs.calendarItemID
            && lhs.attendees == rhs.attendees && lhs.participationStatus == rhs.participationStatus
            && lhs.calDAVInvitation == rhs.calDAVInvitation && lhs.calDAVSourceID == rhs.calDAVSourceID
            && lhs.calDAVOccurrence == rhs.calDAVOccurrence && lhs.sourceProvider == rhs.sourceProvider
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(title)
        hasher.combine(start)
        hasher.combine(end)
        hasher.combine(isAllDay)
        hasher.combine(url)
        hasher.combine(location)
        hasher.combine(notes)
        hasher.combine(calendarName)
        hasher.combine(calendarItemID)
        hasher.combine(attendees)
        hasher.combine(participationStatus)
        hasher.combine(calDAVInvitation)
        hasher.combine(calDAVOccurrence)
        hasher.combine(calDAVSourceID)
        hasher.combine(sourceProvider)
    }

    public func matchingLocalCalendarItemID(in events: [Self]) -> String? {
        let identifiers = Set(events.compactMap { event -> String? in
            guard event.title == title, event.start == start, event.end == end, event.isAllDay == isAllDay else { return nil }
            return event.calendarItemID
        })
        return identifiers.count == 1 ? identifiers.first : nil
    }

    public static func parse(_ text: String, timeZone: TimeZone = .current) -> [Self] {
        components(text, resourceURL: nil).compactMap { makeEvent($0, timeZone: timeZone) }
    }

    public static func parse(
        _ documents: [String], in range: Range<Date>, timeZone: TimeZone = .current, attendeeAccount: String? = nil
    ) -> [Self] {
        parseCalDAV(documents.map { ($0, nil) }, in: range, timeZone: timeZone, attendeeAccount: attendeeAccount)
    }

    package static func parseCalDAV(
        _ documents: [(text: String, resourceURL: URL?)], in range: Range<Date>, timeZone: TimeZone, attendeeAccount: String?,
        inbox: [(text: String, resourceURL: URL?)] = []
    ) -> [Self] {
        let account = nonempty(attendeeAccount)?.lowercased()
        var records = documents.flatMap { components($0.text, resourceURL: $0.resourceURL) }
        if !inbox.isEmpty {
            let messages = inbox.flatMap { components($0.text, resourceURL: $0.resourceURL, fromInbox: true) }
            records = mergingInbox(messages, into: records, timeZone: timeZone, account: account)
        }
        var overrides: [String: Set<Date>] = [:]
        for record in records {
            guard let uid = record.fields["UID"]?.1,
                  let field = record.fields["RECURRENCE-ID"],
                  let original = date(from: field, defaultZone: timeZone) else { continue }
            overrides[uid, default: []].insert(original)
        }
        return records.flatMap { record -> [Self] in
            guard let event = makeEvent(record, timeZone: timeZone, attendeeAccount: account) else { return [] }
            guard record.fields["RECURRENCE-ID"] == nil,
                  let field = record.fields["DTSTART"] else { return [event] }
            var recurrenceCalendar = Calendar(identifier: .gregorian)
            recurrenceCalendar.timeZone = Self.timeZone(for: field, defaultZone: timeZone)
            var omitted = Set(record.excludedDates.flatMap { dates(from: $0, timeZone: timeZone) })
            if let uid = record.fields["UID"]?.1 { omitted.formUnion(overrides[uid] ?? []) }
            let earliest = range.lowerBound.addingTimeInterval(-event.end.timeIntervalSince(event.start))
            var starts = Set(record.addedDates.flatMap { dates(from: $0, timeZone: timeZone) })
            if let rule = record.fields["RRULE"]?.1 {
                starts.formUnion(recurrences(of: event.start, rule: rule, in: earliest..<range.upperBound, calendar: recurrenceCalendar))
            }
            starts.insert(event.start)
            return starts.subtracting(omitted).map { start in
                let duration = event.end.timeIntervalSince(event.start)
                let dayCount = recurrenceCalendar.dateComponents([.day], from: event.start, to: event.end).day ?? 1
                let allDayEnd = event.isAllDay ? recurrenceCalendar.date(byAdding: .day, value: dayCount, to: start) : nil
                var occurrence = Self(title: event.title, start: start, end: allDayEnd ?? start.addingTimeInterval(duration),
                                      isAllDay: event.isAllDay, url: event.url, location: event.location, notes: event.notes,
                                      attendees: event.attendees, participationStatus: event.participationStatus,
                                      calendarColor: event.calendarColor)
                occurrence.calDAVInvitation = event.calDAVInvitation
                if let identity = event.calDAVOccurrence {
                    occurrence.calDAVOccurrence = .init(uid: identity.uid, originalStart: start,
                                                        fromInbox: identity.fromInbox, recurring: identity.recurring,
                                                        resourceURL: identity.resourceURL)
                }
                return occurrence
            }
        }.filter { $0.start < range.upperBound && $0.end >= range.lowerBound }
    }

    private typealias Property = (String, String)

    private struct Component {
        var resourceURL: URL?
        var fromInbox = false
        var cancelled = false
        var fields: [String: Property] = [:]
        var excludedDates: [Property] = []
        var addedDates: [Property] = []
        var attendees: [Property] = []
        var attendeeLines: [Range<Int>] = []
    }

    private struct ComponentKey: Hashable {
        let uid: String
        let recurrenceID: Date?
    }

    private static func mergingInbox(
        _ messages: [Component], into calendar: [Component], timeZone: TimeZone, account: String?
    ) -> [Component] {
        func key(_ record: Component) -> ComponentKey? {
            guard let uid = nonempty(record.fields["UID"]?.1) else { return nil }
            let original = record.fields["RECURRENCE-ID"].flatMap { date(from: $0, defaultZone: timeZone) }
            return ComponentKey(uid: uid, recurrenceID: original)
        }
        func response(_ record: Component) -> ParticipationStatus? {
            guard let account else { return nil }
            let attendees = record.attendees.compactMap(attendee(from:)).filter { $0.address == account }
            return ownParticipationStatus(attendees.map(\.participationStatus))
        }
        var result = calendar
        var indices: [ComponentKey: Int] = [:]
        for (index, record) in calendar.enumerated() {
            if let id = key(record) { indices[id] = index }
        }
        for message in messages {
            guard let id = key(message) else { continue }
            guard let index = indices[id] else {
                indices[id] = result.count
                result.append(message)
                continue
            }
            let existing = result[index]
            let sequence = Int(message.fields["SEQUENCE"]?.1 ?? "") ?? 0
            let current = Int(existing.fields["SEQUENCE"]?.1 ?? "") ?? 0
            // A stale REQUEST cannot reset a reply already recorded in the calendar.
            if sequence > current || (sequence == current && message.cancelled && !existing.cancelled) {
                result[index] = message
            } else if sequence == current, !existing.cancelled, response(message) == .declined,
                      response(existing) == nil || response(existing) == .needsAction {
                result[index] = message
            }
        }
        return result
    }

    private static func components(_ text: String, resourceURL: URL?, fromInbox: Bool = false) -> [Component] {
        var lines: [(text: String, range: Range<Int>)] = []
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            let value = line.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if let last = lines.last, value.first == " " || value.first == "\t" {
                lines[lines.count - 1] = (last.text + value.dropFirst(), last.range.lowerBound..<(index + 1))
            } else {
                lines.append((value, index..<(index + 1)))
            }
        }

        var records: [Component] = []
        var component: Component?
        var nestedComponents = 0
        var method: String?
        for (rawLine, lineRange) in lines {
            let line = normalizeAttendeeLine(rawLine)
            if line == "BEGIN:VCALENDAR" {
                method = nil
            } else if component == nil, line.uppercased().hasPrefix("METHOD:") {
                method = line.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            } else if line == "BEGIN:VEVENT" {
                component = Component(resourceURL: resourceURL, fromInbox: fromInbox, cancelled: method == "CANCEL")
                nestedComponents = 0
            } else if var record = component, line == "END:VEVENT" {
                let status = record.fields["STATUS"]?.1.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                record.cancelled = record.cancelled || status == "CANCELLED" || status == "CANCELED"
                if !fromInbox || method == nil || method == "REQUEST" || method == "CANCEL" {
                    records.append(record)
                }
                component = nil
            } else if component != nil, line.hasPrefix("BEGIN:") {
                nestedComponents += 1
            } else if component != nil, line.hasPrefix("END:") {
                nestedComponents -= 1
            } else if component != nil, nestedComponents == 0, let colon = contentSeparator(in: line) {
                let header = String(line[..<colon])
                let name = header.prefix { $0 != ";" }.uppercased()
                let property = (header, String(line[line.index(after: colon)...]))
                switch name {
                case "EXDATE": component?.excludedDates.append(property)
                case "RDATE": component?.addedDates.append(property)
                case "ATTENDEE":
                    component?.attendees.append(property)
                    component?.attendeeLines.append(lineRange)
                default: component?.fields[name] = property
                }
            }
        }
        return records
    }

    private static func normalizeAttendeeLine(_ line: String) -> String {
        // WeCom can use a colon instead of an equals sign before the quoted common name.
        let prefix = "ATTENDEE;CN:\""
        guard line.prefix(prefix.count).uppercased() == prefix else { return line }
        return "ATTENDEE;CN=\"" + line.dropFirst(prefix.count)
    }

    private static func contentSeparator(in line: String) -> String.Index? {
        var inQuotes = false
        for index in line.indices {
            let character = line[index]
            if character == "\"" { inQuotes.toggle() }
            if character == ":", !inQuotes { return index }
        }
        return nil
    }

    private static let parameterPattern = try? NSRegularExpression(pattern: #";([A-Za-z0-9-]+)=(\"[^\"]*\"|[^;]*)"#)

    private struct Attendee {
        let name: String?
        let address: String?
        let participationStatus: ParticipationStatus
    }

    private static func parameters(in header: String) -> [String: String] {
        let range = NSRange(header.startIndex..., in: header)
        var parameters: [String: String] = [:]
        for match in parameterPattern?.matches(in: header, range: range) ?? [] {
            guard let key = Range(match.range(at: 1), in: header),
                  let value = Range(match.range(at: 2), in: header) else { continue }
            parameters[header[key].uppercased()] = decodeParameter(header[value])
        }
        return parameters
    }

    private static func attendee(from field: Property) -> Attendee? {
        let parameters = parameters(in: field.0)
        switch parameters["CUTYPE"]?.uppercased() {
        case "ROOM", "RESOURCE": return nil
        default: break
        }
        let address = attendeeDisplayName(name: nil, address: URL(string: field.1))
        let status = parameters["PARTSTAT"].map { normalizedParticipationStatus($0) } ?? .needsAction
        return Attendee(name: nonempty(parameters["CN"]) ?? address, address: address?.lowercased(),
                        participationStatus: status)
    }

    private static func invitation(
        for record: Component, attendeeAccount: String, ownAttendees: [Attendee]
    ) -> CalDAVInvitation? {
        guard ownAttendees.count == 1, let resourceURL = record.resourceURL, resourceURL.pathExtension.lowercased() == "ics",
              let uid = nonempty(record.fields["UID"]?.1),
              let organizer = record.fields["ORGANIZER"],
              let organizerAddress = attendeeDisplayName(name: nil, address: URL(string: organizer.1)),
              organizerAddress.lowercased() != attendeeAccount else { return nil }
        let agent = parameters(in: organizer.0)["SCHEDULE-AGENT"]?.uppercased() ?? "SERVER"
        guard agent == "SERVER" else { return nil }
        let recurrenceID = record.fields["RECURRENCE-ID"]?.1
        // Replying to a recurrence master would affect the whole series.
        guard recurrenceID != nil || (record.fields["RRULE"] == nil && record.addedDates.isEmpty) else { return nil }
        return .init(resourceURL: resourceURL, uid: uid, recurrenceID: recurrenceID)
    }

    private static func calDAVReplyAttendee(
        in text: String, for event: Self, attendeeAccount: String, timeZone: TimeZone
    ) -> (property: Property, lines: Range<Int>, status: ParticipationStatus)? {
        guard let target = event.calDAVInvitation, let account = nonempty(attendeeAccount)?.lowercased() else { return nil }
        let matches = components(text, resourceURL: target.resourceURL).filter { record in
            record.fields["UID"]?.1 == target.uid && record.fields["RECURRENCE-ID"]?.1 == target.recurrenceID
                && record.fields["DTSTART"].flatMap { date(from: $0, defaultZone: timeZone) } == event.start
        }
        guard matches.count == 1, let record = matches.first, !record.cancelled else { return nil }
        let own = record.attendees.enumerated().compactMap { index, property -> (Int, Attendee)? in
            guard let value = attendee(from: property), value.address == account else { return nil }
            return (index, value)
        }
        guard invitation(for: record, attendeeAccount: account, ownAttendees: own.map(\.1)) == target,
              let (index, attendee) = own.first else { return nil }
        return (record.attendees[index], record.attendeeLines[index], attendee.participationStatus)
    }

    package static func calDAVReplyStatus(
        in text: String, for event: Self, attendeeAccount: String, timeZone: TimeZone
    ) -> ParticipationStatus? {
        calDAVReplyAttendee(in: text, for: event, attendeeAccount: attendeeAccount, timeZone: timeZone)?.status
    }

    package static func calDAVReplyPayload(
        in text: String, for event: Self, response: ParticipationStatus, attendeeAccount: String, timeZone: TimeZone
    ) throws -> String {
        guard response != .needsAction,
              let match = calDAVReplyAttendee(in: text, for: event, attendeeAccount: attendeeAccount, timeZone: timeZone),
              match.status == .needsAction else { throw WeComCalendarReplyError.invitationChanged }
        var header = match.property.0
        let value = match.property.1
        let range = NSRange(header.startIndex..., in: header)
        let statuses = (parameterPattern?.matches(in: header, range: range) ?? []).compactMap { parameter -> Range<String.Index>? in
            guard let key = Range(parameter.range(at: 1), in: header), header[key].uppercased() == "PARTSTAT" else { return nil }
            return Range(parameter.range(at: 2), in: header)
        }
        guard statuses.count <= 1 else { throw WeComCalendarReplyError.invitationChanged }
        if let status = statuses.first {
            header.replaceSubrange(status, with: response.rawValue)
        } else {
            header += ";PARTSTAT=\(response.rawValue)"
        }

        var physicalLines = text.components(separatedBy: "\n")
        let lineEnding = physicalLines[match.lines.lowerBound].hasSuffix("\r") ? "\r" : ""
        let folded = foldedCalendarLine("\(header):\(value)").map { $0 + lineEnding }
        physicalLines.replaceSubrange(match.lines, with: folded)
        return physicalLines.joined(separator: "\n")
    }

    private static func foldedCalendarLine(_ value: String) -> [String] {
        var folded: [String] = []
        var line = ""
        for scalar in value.unicodeScalars {
            if line.utf8.count + scalar.utf8.count > 75 {
                folded.append(line)
                line = " "
            }
            line.unicodeScalars.append(scalar)
        }
        folded.append(line)
        return folded
    }

    package func calDAVCreationPayload(uid: UUID, timeZone: TimeZone, now: Date = .now) -> String {
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: ",", with: "\\,")
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = .gmt
        format.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        var lines = [
            "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Nexus//Calendar//EN", "BEGIN:VEVENT",
            "UID:\(uid.uuidString)", "DTSTAMP:\(format.string(from: now))"
        ]
        if isAllDay {
            // DATE values have no UTC offset. The draft has already made the end exclusive.
            format.timeZone = timeZone
            format.dateFormat = "yyyyMMdd"
        }
        let kind = isAllDay ? ";VALUE=DATE" : ""
        lines += ["DTSTART\(kind):\(format.string(from: start))", "DTEND\(kind):\(format.string(from: end))",
                  "SUMMARY:\(escape(title))"]
        if let location { lines.append("LOCATION:\(escape(location))") }
        if let notes { lines.append("DESCRIPTION:\(escape(notes))") }
        lines += ["END:VEVENT", "END:VCALENDAR", ""]
        return lines.flatMap(Self.foldedCalendarLine).joined(separator: "\r\n")
    }

    package static func containsCreatedEvent(in text: String, uid: UUID) -> Bool {
        let records = components(text, resourceURL: nil)
        guard records.count == 1, let record = records.first,
              record.fields["UID"]?.1 == uid.uuidString else { return false }
        return makeEvent(record, timeZone: .current) != nil
    }

    private static func decodeParameter(_ value: Substring) -> String {
        let unquoted = value.first == "\"" && value.last == "\"" ? value.dropFirst().dropLast() : value
        var result = ""
        var characters = unquoted.makeIterator()
        while let character = characters.next() {
            guard character == "^", let escaped = characters.next() else {
                result.append(character)
                continue
            }
            switch escaped {
            case "^": result.append("^")
            case "'": result.append("\"")
            case "n", "N": result.append("\n")
            default: result.append("^"); result.append(escaped)
            }
        }
        return result
    }

    /// WeCom invitations can omit, blank or use an unfamiliar response value before
    /// the user replies. Only a recognised explicit decline may hide the event.
    static func normalizedParticipationStatus(_ raw: String) -> ParticipationStatus {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .needsAction }
        let normalized = trimmed.uppercased().replacingOccurrences(of: "_", with: "-")
        return ParticipationStatus(rawValue: normalized) ?? .needsAction
    }

    static func ownParticipationStatus(_ responses: [ParticipationStatus]) -> ParticipationStatus? {
        guard let first = responses.first, responses.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    private static let weekdays = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

    private static func recurrences(of origin: Date, rule: String, in range: Range<Date>, calendar: Calendar) -> [Date] {
        var parts: [String: String] = [:]
        for part in rule.uppercased().split(separator: ";") {
            let field = part.split(separator: "=", maxSplits: 1)
            if field.count == 2 { parts[String(field[0])] = String(field[1]) }
        }
        // Some weekly series repeat the start time in the rule. Such constraints
        // are redundant for a single slot and must not discard the entire week.
        let timeParts: [(String, Calendar.Component)] = [("BYHOUR", .hour), ("BYMINUTE", .minute), ("BYSECOND", .second)]
        for (key, component) in timeParts {
            if let value = parts.removeValue(forKey: key), Int(value) != calendar.component(component, from: origin) {
                return []
            }
        }
        guard Set(parts.keys).isSubset(of: ["FREQ", "INTERVAL", "UNTIL", "COUNT", "BYDAY", "WKST"]),
              let frequency = parts["FREQ"], ["DAILY", "WEEKLY"].contains(frequency) else { return [] }
        let interval = max(1, parts["INTERVAL"].flatMap(Int.init) ?? 1)
        let originWeekday = calendar.component(.weekday, from: origin)
        let byDay = parts["BYDAY"]?.split(separator: ",") ?? []
        let selected = byDay.compactMap { weekdays.firstIndex(of: String($0)).map { $0 + 1 } }
        guard selected.count == byDay.count else { return [] }
        let allowed = selected.isEmpty && frequency == "WEEKLY" ? [originWeekday] : selected
        var recurrenceCalendar = calendar
        recurrenceCalendar.firstWeekday = parts["WKST"].flatMap { weekdays.firstIndex(of: $0) }.map { $0 + 1 } ?? 2
        let originDay = recurrenceCalendar.startOfDay(for: origin)
        let originWeek = recurrenceCalendar.dateInterval(of: .weekOfYear, for: origin)?.start ?? originDay
        let until = parts["UNTIL"].flatMap { date(from: ("UNTIL", $0), defaultZone: recurrenceCalendar.timeZone) }
        let count = parts["COUNT"].flatMap(Int.init)
        let time = recurrenceCalendar.dateComponents([.hour, .minute, .second], from: origin)
        var day = count == nil ? max(originDay, recurrenceCalendar.startOfDay(for: range.lowerBound)) : originDay
        var occurrences = 0
        var result: [Date] = []
        while day < range.upperBound {
            let weekday = recurrenceCalendar.component(.weekday, from: day)
            let units = frequency == "WEEKLY"
                ? recurrenceCalendar.dateComponents([.weekOfYear], from: originWeek, to: day).weekOfYear ?? 0
                : recurrenceCalendar.dateComponents([.day], from: originDay, to: day).day ?? 0
            if units % interval == 0, allowed.isEmpty || allowed.contains(weekday),
               let date = recurrenceCalendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                                  second: time.second ?? 0, of: day, matchingPolicy: .strict),
               date >= origin {
                if let until, date > until { break }
                occurrences += 1
                if let count, occurrences > count { break }
                if range.contains(date) { result.append(date) }
            }
            guard let tomorrow = recurrenceCalendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = tomorrow
        }
        return result
    }

    private static func dates(from field: Property, timeZone: TimeZone) -> [Date] {
        field.1.split(separator: ",").compactMap { date(from: (field.0, String($0)), defaultZone: timeZone) }
    }

    private static func makeEvent(_ record: Component, timeZone: TimeZone, attendeeAccount: String? = nil) -> Self? {
        let fields = record.fields
        guard !record.cancelled,
              let start = fields["DTSTART"], let startDate = date(from: start, defaultZone: timeZone) else { return nil }
        let allDay = start.1.count == 8
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.timeZone(for: start, defaultZone: timeZone)
        let endDate = fields["DTEND"].flatMap { date(from: $0, defaultZone: timeZone) }
            ?? (allDay ? calendar.date(byAdding: .day, value: 1, to: startDate) : nil) ?? startDate
        let title = fields["SUMMARY"].map { unescapeText($0.1).replacingOccurrences(of: "\n", with: " ") } ?? ""
        let attendees = record.attendees.compactMap(attendee(from:))
        let ownAttendees = attendees.filter { attendeeAccount != nil && $0.address == attendeeAccount }
        let response = ownParticipationStatus(ownAttendees.map(\.participationStatus))
        var event = Self(title: title, start: startDate, end: endDate, isAllDay: allDay,
                         url: fields["URL"].flatMap { URL(string: $0.1) },
                         location: fields["LOCATION"].map { unescapeText($0.1) },
                         notes: fields["DESCRIPTION"].map { unescapeText($0.1) },
                         attendees: attendees.compactMap(\.name), participationStatus: response)
        if let attendeeAccount {
            event.calDAVInvitation = invitation(for: record, attendeeAccount: attendeeAccount, ownAttendees: ownAttendees)
            if let uid = nonempty(fields["UID"]?.1) {
                let original = fields["RECURRENCE-ID"].flatMap { date(from: $0, defaultZone: timeZone) } ?? startDate
                let recurring = fields["RRULE"] != nil || fields["RECURRENCE-ID"] != nil || !record.addedDates.isEmpty
                event.calDAVOccurrence = .init(uid: uid, originalStart: original, fromInbox: record.fromInbox,
                                              recurring: recurring, resourceURL: record.resourceURL)
            }
        }
        return event
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private static func unescapeText(_ value: String) -> String {
        var result = ""
        var characters = value.makeIterator()
        while let character = characters.next() {
            guard character == "\\", let escaped = characters.next() else {
                result.append(character)
                continue
            }
            switch escaped {
            case "n", "N": result.append("\n")
            case ",", ";", "\\": result.append(escaped)
            default: result.append("\\"); result.append(escaped)
            }
        }
        return result
    }

    private static func timeZone(for field: Property, defaultZone: TimeZone) -> TimeZone {
        if field.1.hasSuffix("Z") { return TimeZone(secondsFromGMT: 0) ?? defaultZone }
        guard let parameter = field.0.split(separator: ";").first(where: { $0.hasPrefix("TZID=") }) else {
            return defaultZone
        }
        let id = parameter.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        if let zone = TimeZone(identifier: id) { return zone }
        // WeCom uses fixed-offset identifiers such as TZ08.
        if id.hasPrefix("TZ"), let hours = Int(id.dropFirst(2)), (-12...14).contains(hours),
           let zone = TimeZone(secondsFromGMT: hours * 3600) { return zone }
        return defaultZone
    }

    private static func date(from field: Property, defaultZone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.isLenient = false
        let value = field.1
        formatter.dateFormat = value.hasSuffix("Z") ? "yyyyMMdd'T'HHmmss'Z'"
            : value.count == 8 ? "yyyyMMdd" : "yyyyMMdd'T'HHmmss"
        formatter.timeZone = timeZone(for: field, defaultZone: defaultZone)
        return formatter.date(from: value)
    }
}
