import Foundation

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
}

public struct WorkspaceCalendarAgenda: Sendable {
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

    public init(events: [WorkspaceCalendarEvent], now: Date = .now, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let upcoming = WorkspaceCalendarEvent.upcoming(in: events, now: now)
            .filter { $0.participationStatus != .declined }
        let grouped = Dictionary(grouping: upcoming) { event in
            // A meeting that began earlier still belongs to today while it is in progress.
            calendar.startOfDay(for: max(event.start, now))
        }
        days = grouped.sorted { $0.key < $1.key }.map { date, events in
            Day(date: date, isToday: date == today, events: events)
        }
    }
}

public struct WorkspaceCalendarEvent: Hashable, Codable, Sendable {
    public enum ParticipationStatus: String, Codable, Sendable {
        case needsAction = "NEEDS-ACTION"
        case accepted = "ACCEPTED"
        case tentative = "TENTATIVE"
        case declined = "DECLINED"
    }

    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let url: URL?
    public let location: String?
    public let notes: String?
    public let calendarName: String?
    public let calendarItemID: String?
    public let attendees: [String]
    public let participationStatus: ParticipationStatus?

    public init(
        title: String, start: Date, end: Date, isAllDay: Bool, url: URL?,
        location: String? = nil, notes: String? = nil, calendarName: String? = nil, calendarItemID: String? = nil,
        attendees: [String] = [], participationStatus: ParticipationStatus? = nil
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
        return lhs.title < rhs.title
    }

    public static func next(in events: [Self], now: Date = .now) -> Self? {
        let remaining = events.filter { $0.end > now || $0.start >= now }
        return remaining.filter { !$0.isAllDay }.min(by: ordered) ?? remaining.min(by: ordered)
    }

    public static func upcoming(in events: [Self], now: Date = .now) -> [Self] {
        Set(events.filter { $0.end > now || $0.start >= now }).sorted(by: ordered)
    }

    public func matchingLocalCalendarItemID(in events: [Self]) -> String? {
        let identifiers = Set(events.compactMap { event -> String? in
            guard event.title == title, event.start == start, event.end == end, event.isAllDay == isAllDay else { return nil }
            return event.calendarItemID
        })
        return identifiers.count == 1 ? identifiers.first : nil
    }

    public static func parse(_ text: String, timeZone: TimeZone = .current) -> [Self] {
        components(text).compactMap { makeEvent($0, timeZone: timeZone) }
    }

    public static func parse(
        _ documents: [String], in range: Range<Date>, timeZone: TimeZone = .current, attendeeAccount: String? = nil
    ) -> [Self] {
        let records = documents.flatMap(components)
        let account = nonempty(attendeeAccount)?.lowercased()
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
                return Self(title: event.title, start: start, end: allDayEnd ?? start.addingTimeInterval(duration),
                            isAllDay: event.isAllDay, url: event.url, location: event.location, notes: event.notes,
                            attendees: event.attendees, participationStatus: event.participationStatus)
            }
        }.filter { $0.start < range.upperBound && $0.end >= range.lowerBound }
    }

    private typealias Property = (String, String)

    private struct Component {
        var fields: [String: Property] = [:]
        var excludedDates: [Property] = []
        var addedDates: [Property] = []
        var attendees: [Property] = []
    }

    private static func components(_ text: String) -> [Component] {
        var lines: [String] = []
        for line in text.components(separatedBy: "\n") {
            let value = line.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if !lines.isEmpty, value.first == " " || value.first == "\t" {
                lines[lines.count - 1].append(contentsOf: value.dropFirst())
            } else {
                lines.append(value)
            }
        }

        var records: [Component] = []
        var component: Component?
        var nestedComponents = 0
        for rawLine in lines {
            let line = normalizeAttendeeLine(rawLine)
            if line == "BEGIN:VEVENT" {
                component = Component()
                nestedComponents = 0
            } else if let record = component, line == "END:VEVENT" {
                records.append(record)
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
                case "ATTENDEE": component?.attendees.append(property)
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
        let participationStatus: ParticipationStatus?
    }

    private static func attendee(from field: Property) -> Attendee? {
        let header = field.0
        let range = NSRange(header.startIndex..., in: header)
        var parameters: [String: String] = [:]
        for match in parameterPattern?.matches(in: header, range: range) ?? [] {
            guard let key = Range(match.range(at: 1), in: header),
                  let value = Range(match.range(at: 2), in: header) else { continue }
            parameters[header[key].uppercased()] = decodeParameter(header[value])
        }
        switch parameters["CUTYPE"]?.uppercased() {
        case "ROOM", "RESOURCE": return nil
        default: break
        }
        let address = attendeeDisplayName(name: nil, address: URL(string: field.1))
        let status = (parameters["PARTSTAT"] ?? ParticipationStatus.needsAction.rawValue).uppercased()
        return Attendee(name: nonempty(parameters["CN"]) ?? address, address: address?.lowercased(),
                        participationStatus: ParticipationStatus(rawValue: status))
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

    private static let weekdays = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

    private static func recurrences(of origin: Date, rule: String, in range: Range<Date>, calendar: Calendar) -> [Date] {
        var parts: [String: String] = [:]
        for part in rule.uppercased().split(separator: ";") {
            let field = part.split(separator: "=", maxSplits: 1)
            if field.count == 2 { parts[String(field[0])] = String(field[1]) }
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
        guard fields["STATUS"]?.1.uppercased() != "CANCELLED",
              let start = fields["DTSTART"], let startDate = date(from: start, defaultZone: timeZone) else { return nil }
        let allDay = start.1.count == 8
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.timeZone(for: start, defaultZone: timeZone)
        let endDate = fields["DTEND"].flatMap { date(from: $0, defaultZone: timeZone) }
            ?? (allDay ? calendar.date(byAdding: .day, value: 1, to: startDate) : nil) ?? startDate
        let title = fields["SUMMARY"].map { unescapeText($0.1).replacingOccurrences(of: "\n", with: " ") } ?? ""
        let attendees = record.attendees.compactMap(attendee(from:))
        let replies = Set(attendees.filter { attendeeAccount != nil && $0.address == attendeeAccount }.map(\.participationStatus))
        return Self(title: title, start: startDate, end: endDate, isAllDay: allDay,
                    url: fields["URL"].flatMap { URL(string: $0.1) },
                    location: fields["LOCATION"].map { unescapeText($0.1) },
                    notes: fields["DESCRIPTION"].map { unescapeText($0.1) },
                    attendees: attendees.compactMap(\.name), participationStatus: replies.count == 1 ? replies.first ?? nil : nil)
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
