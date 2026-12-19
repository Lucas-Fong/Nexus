import Combine
import Foundation

package struct LocalCalendarSource: Identifiable, Equatable {
    package let id: String
    package let calendarTitle: String
    package let accountTitle: String
    package let allowsContentModifications: Bool
    package let color: CalendarColor?

    package init(id: String, calendarTitle: String, accountTitle: String, allowsContentModifications: Bool,
                 color: CalendarColor? = nil) {
        self.id = id
        self.calendarTitle = calendarTitle
        self.accountTitle = accountTitle
        self.allowsContentModifications = allowsContentModifications
        self.color = color
    }

    package var title: String { accountTitle.isEmpty ? calendarTitle : "\(calendarTitle) · \(accountTitle)" }

    package var selectionItem: CalendarSelection.Item {
        .init(id: id, title: calendarTitle, account: accountTitle, isReadOnly: !allowsContentModifications, color: color)
    }
}

package enum LocalCalendarCreationError: LocalizedError, Equatable {
    case sourceDisabled, accessRequired, noSelection, noWritableCalendar
    case weComDisconnected, weComNotWritable
    case missingDestination, destinationUnavailable, missingTitle, invalidTime, invalidDay

    package var errorDescription: String? {
        switch self {
        case .sourceDisabled: "请在「工具 → 日历」启用本地日历或企微 CalDAV，并勾选可写日历。企微 CLI 仅用于同步。"
        case .accessRequired: "写入本地日历需要完全访问权限。也可在日历设置中选择可写的企微 CalDAV 日历。"
        case .noSelection: "请在「工具 → 日历」中开启工作台日历并勾选要写入的日历。"
        case .noWritableCalendar: "已勾选的日历只读或不可用，请在日历设置中勾选可写日历。"
        case .weComDisconnected: "请在「工具 → 日历」中重新连接企微 CalDAV。"
        case .weComNotWritable: "未确认所选企微日历可创建日程，请在企微 CalDAV 设置中刷新日历列表或更换日历。"
        case .missingDestination: "请选择要写入的日历。"
        case .destinationUnavailable: "原日历已取消勾选或不可写，请重新选择日历。"
        case .missingTitle: "请输入日程标题。"
        case .invalidTime: "结束时间必须晚于开始时间。"
        case .invalidDay: "结束日期不能早于开始日期。"
        }
    }
}

package struct CalendarEventDestinations: Equatable {
    package enum Target: Hashable, Sendable {
        case local(String)
        case weCom(connection: UUID, sourceID: String)
    }

    package struct Choice: Identifiable, Equatable {
        package let id: Target
        package let title: String
    }

    package let choices: [Choice]
    package let issue: LocalCalendarCreationError?

    package init(local: LocalCalendarDestinations, connection: UUID? = nil,
                 selectedIDs: Set<String> = [], sources: [WeComCalendarSource] = []) {
        var items = local.choices.map { Choice(id: .local($0.id), title: "本地 · \($0.title)") }
        if let connection {
            var seen = Set<String>()
            for source in sources where selectedIDs.contains(source.id) && source.allowsEventCreation == true {
                guard WeComCalendarClient.creationCollection(source.id) != nil, seen.insert(source.id).inserted else { continue }
                items.append(Choice(id: .weCom(connection: connection, sourceID: source.id),
                                    title: "企微 CalDAV · \(source.title)"))
            }
        }
        // Two calendars can also have identical names within a single account.
        let groups = Dictionary(grouping: items, by: \.title)
        var indices: [String: Int] = [:]
        choices = items.map { item in
            guard (groups[item.title]?.count ?? 0) > 1 else { return item }
            let index = indices[item.title, default: 0] + 1
            indices[item.title] = index
            return Choice(id: item.id, title: "\(item.title)（\(index)）")
        }
        if !items.isEmpty { issue = nil }
        else if selectedIDs.isEmpty { issue = local.issue }
        else { issue = connection == nil ? .weComDisconnected : .weComNotWritable }
    }

    package func contains(_ target: Target?) -> Bool {
        choices.contains { $0.id == target }
    }
}

package struct LocalCalendarDestinations: Equatable {
    package let choices: [LocalCalendarSource]
    package let issue: LocalCalendarCreationError?

    package init(sourceEnabled: Bool, hasFullAccess: Bool, selectedIDs: Set<String>, sources: [LocalCalendarSource]) {
        let writable = sources.filter { selectedIDs.contains($0.id) && $0.allowsContentModifications }
        choices = sourceEnabled && hasFullAccess ? writable : []
        if !sourceEnabled { issue = .sourceDisabled }
        else if !hasFullAccess { issue = .accessRequired }
        else if selectedIDs.isEmpty { issue = .noSelection }
        else if writable.isEmpty { issue = .noWritableCalendar }
        else { issue = nil }
    }

    package func contains(_ id: String?) -> Bool {
        choices.contains { $0.id == id }
    }
}

@MainActor
package final class LocalCalendarEventDraft: ObservableObject {
    package enum State: Equatable { case editing, saving, saved, cancelled, unconfirmed }

    @Published package var title = ""
    @Published package var location = ""
    @Published package var notes = ""
    @Published package var destination: CalendarEventDestinations.Target?
    // EventKit only accepts local identifiers, never a CalDAV collection URL.
    package var calendarID: String? {
        get {
            guard case .local(let id) = destination else { return nil }
            return id
        }
        set { destination = newValue.map(CalendarEventDestinations.Target.local) }
    }
    @Published package private(set) var start: Date
    @Published package var isAllDay = false
    @Published package private(set) var state: State = .editing
    @Published private var timedEnd: Date
    @Published private var selectedLastDay: Date?
    private let calendar: Calendar

    package convenience init(destinations: LocalCalendarDestinations, now: Date = .now,
                             calendar: Calendar = .autoupdatingCurrent) {
        self.init(destinations: CalendarEventDestinations(local: destinations), now: now, calendar: calendar)
    }

    package init(destinations: CalendarEventDestinations, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
        destination = destinations.choices.count == 1 ? destinations.choices.first?.id : nil
        let hour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        let nextSlot = hour.addingTimeInterval(calendar.component(.minute, from: now) < 30 ? 1_800 : 3_600)
        start = nextSlot
        timedEnd = nextSlot.addingTimeInterval(3_600)
    }

    // Keep the clock time separate from the inclusive last day when switching modes.
    package var end: Date {
        get {
            guard isAllDay else { return timedEnd }
            if let selectedLastDay { return selectedLastDay }
            // The default one-hour slot may cross midnight.
            if timedEnd.timeIntervalSince(start) <= 3_600 { return start }
            return calendar.startOfDay(for: timedEnd.addingTimeInterval(-1))
        }
        set {
            if isAllDay { selectedLastDay = newValue }
            else {
                timedEnd = newValue
                selectedLastDay = nil
            }
        }
    }

    package func moveStart(to date: Date) {
        guard date != start else { return }
        if let selectedLastDay {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start),
                                               to: calendar.startOfDay(for: selectedLastDay)).day ?? 0
            self.selectedLastDay = calendar.date(byAdding: .day, value: max(0, days), to: date) ?? date
        }
        let duration = timedEnd.timeIntervalSince(start)
        timedEnd = date.addingTimeInterval(duration > 0 ? duration : 3_600)
        start = date
    }

    package func cancel() {
        if state == .editing { state = .cancelled }
    }

    package func validationIssue(in destinations: LocalCalendarDestinations) -> LocalCalendarCreationError? {
        if let issue = destinations.issue { return issue }
        if destination == nil { return .missingDestination }
        if !destinations.contains(calendarID) { return .destinationUnavailable }
        return fieldIssue
    }

    package func validationIssue(in destinations: CalendarEventDestinations) -> LocalCalendarCreationError? {
        if let issue = destinations.issue { return issue }
        if destination == nil { return .missingDestination }
        if !destinations.contains(destination) { return .destinationUnavailable }
        return fieldIssue
    }

    private var fieldIssue: LocalCalendarCreationError? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .missingTitle }
        if isAllDay {
            if calendar.startOfDay(for: end) < calendar.startOfDay(for: start) { return .invalidDay }
        } else if end <= start { return .invalidTime }
        return nil
    }

    private func makeEvent() throws -> WorkspaceCalendarEvent {
        var eventStart = start
        var eventEnd = end
        if isAllDay {
            // The form includes the final day. Both writers expect the following local midnight.
            guard let lastDay = calendar.dateInterval(of: .day, for: end) else {
                throw LocalCalendarCreationError.invalidDay
            }
            eventStart = calendar.startOfDay(for: start)
            eventEnd = lastDay.end
        }
        return WorkspaceCalendarEvent(title: title, start: eventStart, end: eventEnd, isAllDay: isAllDay,
                                      url: nil, location: location, notes: notes)
    }

    @discardableResult
    package func submitToWeCom(
        to destinations: CalendarEventDestinations,
        write: @MainActor (UUID, String, WorkspaceCalendarEvent, TimeZone) async throws -> Void
    ) async throws -> Bool {
        guard state == .editing else { return false }
        if let issue = validationIssue(in: destinations) { throw issue }
        guard case let .weCom(connection, sourceID) = destination else {
            throw LocalCalendarCreationError.destinationUnavailable
        }
        let event = try makeEvent()
        state = .saving
        do {
            try await write(connection, sourceID, event, calendar.timeZone)
        } catch {
            state = (error as? WeComCalendarCreationError) == .unconfirmed ? .unconfirmed : .editing
            throw error
        }
        state = .saved
        return true
    }

    @discardableResult
    package func submit(
        to destinations: LocalCalendarDestinations,
        write: (String, WorkspaceCalendarEvent) throws -> Void,
        refresh: () -> Void
    ) throws -> Bool {
        guard state == .editing else { return false }
        if let issue = validationIssue(in: destinations) { throw issue }
        guard let calendarID else { throw LocalCalendarCreationError.missingDestination }
        let event = try makeEvent()
        state = .saving
        do {
            try write(calendarID, event)
        } catch {
            state = .editing
            throw error
        }
        state = .saved
        refresh()
        return true
    }
}
