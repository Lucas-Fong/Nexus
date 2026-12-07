public enum WorkspaceStatus: Equatable, Sendable {
    case ready
    case unread
    case busy
    case unconfigured
    case warning
    case error

    public static func summary(of statuses: [Self]) -> Self {
        if statuses.contains(.error) { return .error }
        if statuses.allSatisfy({ $0 == .unconfigured }) { return .unconfigured }
        if statuses.contains(.warning) || statuses.contains(.unconfigured) { return .warning }
        if statuses.contains(.busy) { return .busy }
        if statuses.contains(.unread) { return .unread }
        return .ready
    }
}
