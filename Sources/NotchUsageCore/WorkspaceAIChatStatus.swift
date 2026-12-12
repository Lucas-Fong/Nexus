package struct WorkspaceAIChatStatus {
    package enum Activity {
        case idle, responding, unread, failed

        package var symbol: String? {
            switch self {
            case .idle: nil
            case .responding: "hourglass"
            case .unread: "envelope"
            case .failed: "exclamationmark.triangle"
            }
        }

        var label: String {
            switch self {
            case .idle: "空闲"
            case .responding: "正在回复…"
            case .unread: "有未读更新"
            case .failed: "对话出错"
            }
        }
    }

    package let connection: WorkspaceStatus
    package let connectionDetail: String
    package let activity: Activity
    private let replyDetail: String?

    package init(
        connection: WorkspaceStatus,
        connectionDetail: String,
        isResponding: Bool = false,
        isUnread: Bool = false,
        hasError: Bool = false,
        replyDetail: String? = nil
    ) {
        self.connection = connection
        self.connectionDetail = connectionDetail
        self.replyDetail = replyDetail
        switch (hasError, isResponding, isUnread) {
        case (true, _, _): activity = .failed
        case (_, true, _): activity = .responding
        case (_, _, true): activity = .unread
        default: activity = .idle
        }
    }

    package var detail: String {
        let conversationDetail = if activity == .unread, let replyDetail {
            "\(activity.label) · \(replyDetail)"
        } else {
            replyDetail ?? activity.label
        }
        return "连接：\(connectionDetail)\n对话：\(conversationDetail)"
    }
}
