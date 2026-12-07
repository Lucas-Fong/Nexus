import Foundation

public enum NotionQuickSectionRow: Hashable, Sendable {
    case quickActions
    case collectionStatus
}

public enum NotionQuickSectionLayout {
    public static func rows(hasCollectionStatus: Bool) -> [NotionQuickSectionRow] {
        var rows: [NotionQuickSectionRow] = [.quickActions]
        if hasCollectionStatus {
            rows.append(.collectionStatus)
        }
        return rows
    }
}
