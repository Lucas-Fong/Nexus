import Foundation

public struct TickTickProject: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let closed: Bool
    public let permission: String?
    public let sortOrder: Int64

    public init(id: String, name: String, closed: Bool = false, permission: String? = nil, sortOrder: Int64 = 0) {
        self.id = id
        self.name = name
        self.closed = closed
        self.permission = permission
        self.sortOrder = sortOrder
    }

    public var isWritable: Bool {
        !closed && permission?.lowercased() == "write"
    }

    public var isReadable: Bool {
        guard !closed, let permission = permission?.lowercased() else { return false }
        return permission == "read" || permission == "write"
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, closed, permission, sortOrder
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        closed = try container.decodeIfPresent(Bool.self, forKey: .closed) ?? false
        permission = try container.decodeIfPresent(String.self, forKey: .permission)
        sortOrder = try container.decodeIfPresent(Int64.self, forKey: .sortOrder) ?? 0
    }
}

public struct TickTickTask: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let projectID: String
    public let title: String
    public let startDate: Date?
    public let dueDate: Date?
    public let isAllDay: Bool
    public let status: Int
    public let sortOrder: Int64

    public init(
        id: String,
        projectID: String,
        title: String,
        startDate: Date? = nil,
        dueDate: Date? = nil,
        isAllDay: Bool = false,
        status: Int = 0,
        sortOrder: Int64 = 0
    ) {
        self.id = id
        self.projectID = projectID
        self.title = title
        self.startDate = startDate
        self.dueDate = dueDate
        self.isAllDay = isAllDay
        self.status = status
        self.sortOrder = sortOrder
    }

    public var isCompleted: Bool {
        status != 0
    }

    public var scheduledDate: Date? {
        dueDate ?? startDate
    }

    private enum CodingKeys: String, CodingKey {
        case id, projectID = "projectId", title, startDate, dueDate, isAllDay, status, sortOrder
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        projectID = try container.decode(String.self, forKey: .projectID)
        title = try container.decode(String.self, forKey: .title)
        startDate = TickTickDateParser.parse(try container.decodeIfPresent(String.self, forKey: .startDate))
        dueDate = TickTickDateParser.parse(try container.decodeIfPresent(String.self, forKey: .dueDate))
        isAllDay = try container.decodeIfPresent(Bool.self, forKey: .isAllDay) ?? false
        status = try container.decodeIfPresent(Int.self, forKey: .status) ?? 0
        sortOrder = try container.decodeIfPresent(Int64.self, forKey: .sortOrder) ?? 0
    }
}

public struct TickTickTaskSnapshot: Equatable, Sendable {
    public let tasks: [TickTickTask]
    public let projects: [TickTickProject]
    public let defaultProjectID: String?
    public let fetchedAt: Date
    public let hasPartialFailure: Bool

    public init(
        tasks: [TickTickTask],
        projects: [TickTickProject],
        defaultProjectID: String?,
        fetchedAt: Date,
        hasPartialFailure: Bool = false
    ) {
        self.tasks = tasks
        self.projects = projects
        self.defaultProjectID = defaultProjectID
        self.fetchedAt = fetchedAt
        self.hasPartialFailure = hasPartialFailure
    }
}

public enum TickTickTaskRange: String, Codable, CaseIterable, Sendable {
    case todayAndOverdue
    case today
    case nextThreeDays
    case nextSevenDays
    case nextFourteenDays

    public var title: String {
        switch self {
        case .todayAndOverdue: "今天和逾期"
        case .today: "仅今天"
        case .nextThreeDays: "近 3 天"
        case .nextSevenDays: "近 7 天"
        case .nextFourteenDays: "近 14 天"
        }
    }

    fileprivate var dayCount: Int {
        switch self {
        case .todayAndOverdue, .today: 1
        case .nextThreeDays: 3
        case .nextSevenDays: 7
        case .nextFourteenDays: 14
        }
    }
}

public enum TickTickTaskSelection {
    public static func select(
        _ tasks: [TickTickTask],
        now: Date,
        calendar: Calendar,
        range: TickTickTaskRange = .todayAndOverdue
    ) -> [TickTickTask] {
        let startOfToday = calendar.startOfDay(for: now)
        guard let dayAfterRange = calendar.date(byAdding: .day, value: range.dayCount, to: startOfToday) else {
            return []
        }
        let end = calendar.startOfDay(for: dayAfterRange)
        var uniqueTasks: [(task: TickTickTask, date: Date)] = []
        var seenIDs = Set<String>()

        for task in tasks where !task.isCompleted {
            guard let date = task.scheduledDate,
                  range == .todayAndOverdue || date >= startOfToday else { continue }
            // A task can start within the displayed range and remain open beyond it.
            let start = min(task.startDate ?? date, date)
            guard start < end else { continue }
            guard seenIDs.insert(task.id).inserted else { continue }
            uniqueTasks.append((task, date))
        }

        return uniqueTasks.enumerated().sorted { left, right in
            if left.element.date != right.element.date {
                return left.element.date < right.element.date
            }
            if left.element.task.projectID != right.element.task.projectID {
                return left.element.task.projectID < right.element.task.projectID
            }
            if left.element.task.sortOrder != right.element.task.sortOrder {
                return left.element.task.sortOrder < right.element.task.sortOrder
            }
            return left.offset < right.offset
        }.map(\.element.task)
    }
}

enum TickTickDateParser {
    static func parse(_ value: String?) -> Date? {
        guard let value else { return nil }
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd'T'HH:mm:ssZ"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = format
            if let date = formatter.date(from: value) {
                return date
            }
        }
        return nil
    }
}
