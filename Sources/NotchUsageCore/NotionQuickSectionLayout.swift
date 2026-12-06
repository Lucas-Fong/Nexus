import Foundation

public enum NotionQuickSectionRow: Hashable, Sendable {
    case header
    case quickActions
    case collectionStatus
}

public enum NotionQuickSectionLayout {
    public static func rows(hasCollectionStatus: Bool) -> [NotionQuickSectionRow] {
        var rows: [NotionQuickSectionRow] = [.header, .quickActions]
        if hasCollectionStatus {
            rows.append(.collectionStatus)
        }
        return rows
    }
}
