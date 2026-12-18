import Combine
import Foundation

package struct LocalCalendarSource: Identifiable, Equatable {
    package let id: String
    package let calendarTitle: String
    package let accountTitle: String
    package let allowsContentModifications: Bool

    package init(id: String, calendarTitle: String, accountTitle: String, allowsContentModifications: Bool) {
        self.id = id
        self.calendarTitle = calendarTitle
        self.accountTitle = accountTitle
        self.allowsContentModifications = allowsContentModifications
    }

    package var title: String { accountTitle.isEmpty ? calendarTitle : "\(calendarTitle) · \(accountTitle)" }

    package var selectionItem: CalendarSelection.Item {
        .init(id: id, title: calendarTitle, account: accountTitle, isReadOnly: !allowsContentModifications)
    }
}

package enum LocalCalendarCreationError: LocalizedError, Equatable {
    case sourceDisabled, accessRequired, noSelection, noWritableCalendar
    case missingDestination, destinationUnavailable, missingTitle, invalidTime, invalidDay

    package var errorDescription: String? {
        switch self {
        case .sourceDisabled: "添加日程需要启用 macOS 本地日历。企微 CalDAV 和企微 CLI 暂不支持直接添加。"
        case .accessRequired: "请允许 Nexus 完全访问日历，以便核对并写入所选日历。"
        case .noSelection: "请在「工具 → 日历」中开启工作台日历并勾选要写入的本地日历。"
        case .noWritableCalendar: "已勾选的日历只读或不可用，请在日历设置中勾选可写的本地日历。"
        case .missingDestination: "请选择要写入的日历。"
        case .destinationUnavailable: "原日历已取消勾选或不可写，请重新选择日历。"
        case .missingTitle: "请输入日程标题。"
        case .invalidTime: "结束时间必须晚于开始时间。"
        case .invalidDay: "结束日期不能早于开始日期。"
        }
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
    package enum State: Equatable { case editing, saving, saved, cancelled }

    @Published package var title = ""
    @Published package var location = ""
    @Published package var notes = ""
    @Published package var calendarID: String?
    @Published package private(set) var start: Date
    @Published package var isAllDay = false
    @Published package private(set) var state: State = .editing
    @Published private var timedEnd: Date
    @Published private var selectedLastDay: Date?
    private let calendar: Calendar

    package init(destinations: LocalCalendarDestinations, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
        calendarID = destinations.choices.count == 1 ? destinations.choices.first?.id : nil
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
        if calendarID == nil { return .missingDestination }
        if !destinations.contains(calendarID) { return .destinationUnavailable }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .missingTitle }
        if isAllDay {
            if calendar.startOfDay(for: end) < calendar.startOfDay(for: start) { return .invalidDay }
        } else if end <= start { return .invalidTime }
        return nil
    }

    // One draft belongs to one window. Only a failed write permits a retry.
    @discardableResult
    package func submit(
        to destinations: LocalCalendarDestinations,
        write: (String, WorkspaceCalendarEvent) throws -> Void,
        refresh: () -> Void
    ) throws -> Bool {
        guard state == .editing else { return false }
        if let issue = validationIssue(in: destinations) { throw issue }
        guard let calendarID else { throw LocalCalendarCreationError.missingDestination }
        var eventStart = start
        var eventEnd = end
        if isAllDay {
            // The form includes the final day. EventKit expects the following local midnight.
            guard let lastDay = calendar.dateInterval(of: .day, for: end) else {
                throw LocalCalendarCreationError.invalidDay
            }
            eventStart = calendar.startOfDay(for: start)
            eventEnd = lastDay.end
        }
        let event = WorkspaceCalendarEvent(title: title, start: eventStart, end: eventEnd, isAllDay: isAllDay,
                                           url: nil, location: location, notes: notes)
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
