public enum WorkspaceCardSection: String, CaseIterable, Identifiable, Sendable {
    case aiChat
    case tickTick
    case notion
    case calendar
    case quickCapture

    public var id: Self { self }

    public var title: String {
        switch self {
        case .aiChat: "AI 对话"
        case .tickTick: "滴答清单"
        case .notion: "Notion"
        case .calendar: "日历"
        case .quickCapture: "速记"
        }
    }

    public func isVisible(in preferences: PopupWorkspacePreferences) -> Bool {
        switch self {
        case .aiChat: preferences.codexUsageEnabled || !preferences.visibleConversationSources.isEmpty
        case .tickTick: preferences.tickTickTasksEnabled
        case .notion: preferences.codexUsageEnabled || preferences.notesProvider == .feishu
        case .calendar: preferences.calendarEnabled
        case .quickCapture: true
        }
    }
}

extension Array where Element: Hashable {
    func completingOrder(with defaults: [Element]) -> Self {
        var seen = Set<Element>()
        return (self + defaults).filter { seen.insert($0).inserted }
    }

    mutating func moveOrderItem(_ item: Element, by offset: Int) {
        guard let source = firstIndex(of: item) else { return }
        let boundedOffset = Swift.max(-count, Swift.min(offset, count))
        let destination = Swift.max(0, Swift.min(count - 1, source + boundedOffset))
        remove(at: source)
        insert(item, at: destination)
    }

    mutating func moveOrderItem(_ item: Element, relativeTo target: Element, after: Bool) {
        guard item != target, let source = firstIndex(of: item),
              let targetIndex = firstIndex(of: target) else { return }
        let destination = targetIndex - (source < targetIndex ? 1 : 0) + (after ? 1 : 0)
        remove(at: source)
        insert(item, at: destination)
    }
}
