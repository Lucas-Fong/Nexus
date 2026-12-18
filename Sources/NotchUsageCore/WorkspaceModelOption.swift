public struct WorkspaceModelOption: Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let description: String?

    package func menuLabel(in options: [WorkspaceModelOption]?) -> String {
        if displayName.isEmpty { return id }
        let duplicate = options?.contains { $0.id != id && $0.displayName == displayName } == true
        return duplicate ? "\(displayName) · \(id)" : displayName
    }
}

package struct WorkspaceModelSelection {
    package let option: WorkspaceModelOption?
    package let label: String?
    package let isUnavailable: Bool
    private let isEmpty: Bool

    package init(id: String?, options: [WorkspaceModelOption]?) {
        let match = options?.first { $0.id == id }
        option = match
        label = match?.menuLabel(in: options) ?? id
        // 尚未拿到列表时只显示已保存的 ID，不能据此判断模型不可用。
        isUnavailable = id != nil && options != nil && match == nil
        isEmpty = options?.isEmpty == true
    }

    package func status(isLoading: Bool, failed: Bool) -> String {
        if isLoading { return "读取中" }
        if failed { return "读取失败" }
        if isUnavailable { return "当前不可用" }
        if isEmpty { return "暂无模型" }
        return label == nil ? "自动" : "已指定"
    }
}
