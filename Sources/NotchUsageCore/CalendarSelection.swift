import Foundation

/// A calendar's identity stays independent of its display name and any search filter.
package struct CalendarSelection {
    package struct Item: Identifiable {
        package let id: String
        package let title: String
        package let account: String
        package let isReadOnly: Bool
        package let color: CalendarColor?

        package init(id: String, title: String, account: String = "", isReadOnly: Bool = false,
                     color: CalendarColor? = nil) {
            self.id = id
            self.title = title
            self.account = account
            self.isReadOnly = isReadOnly
            self.color = color
        }
    }

    package let items: [Item]
    package let selectedIDs: Set<String>

    package init(items: [Item], selectedIDs: Set<String>) {
        self.items = items
        self.selectedIDs = selectedIDs
    }

    package var selected: [Item] { items.filter { selectedIDs.contains($0.id) } }
    package var availableIDs: Set<String> { Set(items.map(\.id)) }

    package var summary: String {
        let choices = selected
        if choices.isEmpty {
            return selectedIDs.isEmpty ? "尚未选择日历" : "已选 \(selectedIDs.count) 个，等待核对列表"
        }
        let names = choices.prefix(2).map(\.title).joined(separator: "、")
        let suffix = choices.count > 2 ? "等" : ""
        return "已选 \(choices.count) 个 · \(names)\(suffix)"
    }

    package func matching(_ query: String) -> [Item] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return items }
        return items.filter { $0.title.localizedStandardContains(term) || $0.account.localizedStandardContains(term) }
    }
}
