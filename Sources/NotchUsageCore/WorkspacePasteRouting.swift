import Foundation

public enum IncomingContent: Equatable, Sendable {
    case httpsURL(URL)
    case invalidURL
    case text(String)
    case images([Data])
    case invalidImage
}

public enum WorkspacePasteRoute: String, CaseIterable, Identifiable, Sendable {
    case tasks
    case collection
    case douyin

    public var id: Self { self }

    public var title: String {
        switch self {
        case .tasks: "待办"
        case .collection: "网页收藏"
        case .douyin: "抖音转录"
        }
    }
}

public struct WorkspacePasteRouting: Codable, Equatable, Sendable {
    public var tasks = true
    public var collection = true
    public var douyin = true

    public init() {}

    public func disabledRoute(for route: WorkspacePasteRoute) -> WorkspacePasteRoute? {
        if route == .douyin, !collection { return .collection }
        return self[route] ? nil : route
    }

    public subscript(route: WorkspacePasteRoute) -> Bool {
        get {
            switch route {
            case .tasks: tasks
            case .collection: collection
            case .douyin: douyin
            }
        }
        set {
            switch route {
            case .tasks: tasks = newValue
            case .collection: collection = newValue
            case .douyin: douyin = newValue
            }
        }
    }
}

public enum WorkspacePasteIntent: Equatable, Sendable {
    case douyin(String)
    case content(IncomingContent)

    public static func resolve(
        rawText: String?,
        readIncoming: () -> IncomingContent?
    ) -> Self? {
        if let rawText, DouyinVideoLink.parse(rawText) != nil {
            return .douyin(rawText)
        }
        if let rawText, let note = XiaohongshuNoteLink.parse(rawText) {
            return .content(.httpsURL(note))
        }
        guard let content = readIncoming() else { return nil }
        if case let .httpsURL(url) = content, DouyinVideoLink.parse(url.absoluteString) != nil {
            return .douyin(url.absoluteString)
        }
        return .content(content)
    }

    public var route: WorkspacePasteRoute {
        switch self {
        case .douyin: .douyin
        case .content(.httpsURL), .content(.invalidURL): .collection
        case .content(.text), .content(.images), .content(.invalidImage): .tasks
        }
    }
}
