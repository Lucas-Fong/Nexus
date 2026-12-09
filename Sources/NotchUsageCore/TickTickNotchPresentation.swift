import Foundation

public enum TickTickNotchPresentation {
    public static func visibleTasks(
        for state: TickTickLoadState,
        range: TickTickTaskRange,
        includesOverdue: Bool,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [TickTickTask] {
        guard showsTaskContent(for: state), let snapshot = state.snapshot else { return [] }
        return TickTickTaskSelection.select(
            snapshot.tasks, now: now, calendar: calendar, range: range, includesOverdue: includesOverdue
        )
    }

    public static func taskDateLabel(
        for task: TickTickTask,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> String? {
        guard let date = task.scheduledDate else { return nil }
        let today = calendar.startOfDay(for: now)
        guard date >= today else { return "已逾期" }

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let dateLabel: String
        switch calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day {
        case 0: dateLabel = "今天"
        case 1: dateLabel = "明天"
        case 2: dateLabel = "后天"
        default:
            formatter.dateStyle = .short
            dateLabel = formatter.string(from: date)
        }
        var label = dateLabel
        if !task.isAllDay {
            formatter.dateStyle = .none
            formatter.timeStyle = .short
            label += " \(formatter.string(from: date))"
        }
        if let start = task.startDate, start < calendar.startOfDay(for: date) {
            label += " 截止"
        }
        return label
    }

    public static func showsTaskContent(for state: TickTickLoadState) -> Bool {
        switch state {
        case .disconnected, .reconnectRequired, .incompatible:
            false
        case .loading, .loaded, .failed:
            true
        }
    }

    /// Background refreshes retain any cached tasks. A transient loading line would
    /// make the notch panel grow and then contract again when the refresh completes.
    public static func secondaryMessage(for state: TickTickLoadState) -> String? {
        switch state {
        case let .loaded(_, warning: warning):
            warning
        case let .failed(cached: _, message: message):
            message
        case .disconnected, .loading, .incompatible, .reconnectRequired:
            nil
        }
    }
}
