import CryptoKit
import Darwin
import Foundation

public enum WeComCLICalendarRefreshPolicy {
    public static let automaticIntervalMinutes = 15
    public static let automaticInterval = TimeInterval(automaticIntervalMinutes * 60)

    public static func shouldRefresh(lastRequest: Date?, now: Date, force: Bool = false) -> Bool {
        if force { return true }
        guard let lastRequest else { return true }
        return now.timeIntervalSince(lastRequest) >= automaticInterval
    }
}

public enum WeComCLICalendarError: LocalizedError, Sendable {
    case missingCLI, missingAuthorization, failed, timedOut, invalidResponse

    public var errorDescription: String? {
        switch self {
        case .missingCLI: "未找到企业微信 CLI。"
        case .missingAuthorization: "请先为 Nexus 配置企业微信 CLI 授权。"
        case .failed: "企业微信 CLI 查询失败，请检查日程权限是否到期。"
        case .timedOut: "企业微信 CLI 查询超时，稍后重试。"
        case .invalidResponse: "企微返回的日程数据不完整，稍后重试。"
        }
    }
}

public struct WeComCLICalendarAgenda: Sendable {
    private struct Reply: Decodable, Sendable {
        let scheduleList: [Schedule]
        let scheduleListCount: Int?
        let hasMore: Bool?
        let nextCursor: String?
    }

    private struct Schedule: Decodable, Sendable {
        struct Meeting: Decodable, Sendable { let meetingLink: String? }
        struct Room: Decodable, Sendable { let meetingRoomName: String? }
        struct Attendee: Decodable, Sendable { let name: String? }
        struct Zone: Decodable, Sendable {
            let timezoneId: String?
            let timezoneOffset: Int?

            var value: TimeZone? {
                timezoneId.flatMap(TimeZone.init(identifier:))
                    ?? timezoneOffset.flatMap(TimeZone.init(secondsFromGMT:))
            }
        }

        let calId: String?
        let calendarName: String?
        let subject: String?
        let beginTime: String?
        let endTime: String?
        let isAllDay: Bool?
        let description: String?
        let meeting: Meeting?
        let meetingRoom: Room?
        let location: String?
        let attendees: [Attendee]?
        let timezone: Zone?
    }

    private let schedules: [Schedule]
    private let now: Date
    private let calendar: Calendar

    public init(data: Data, now: Date = .now, calendar: Calendar = .current) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let reply = try? decoder.decode(Reply.self, from: data),
              reply.scheduleListCount.map({ $0 == reply.scheduleList.count }) ?? true,
              reply.hasMore != true, reply.nextCursor?.isEmpty != false else {
            throw WeComCLICalendarError.invalidResponse
        }
        self.init(schedules: reply.scheduleList, now: now, calendar: calendar)
    }

    private init(schedules: [Schedule], now: Date, calendar: Calendar) {
        self.schedules = schedules
        self.now = now
        self.calendar = calendar
    }

    public var reachedResponseLimit: Bool { schedules.count >= 100 }

    fileprivate func merging(_ page: WeComCLICalendarAgenda) -> Self {
        Self(schedules: schedules + page.schedules, now: now, calendar: calendar)
    }

    public var sources: [WeComCalendarSource] {
        var names: [String: String] = [:]
        for schedule in schedules {
            if let id = schedule.calId, !id.isEmpty,
               let name = schedule.calendarName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                names[id] = name
            }
        }
        return names.map { WeComCalendarSource(id: $0.key, title: $0.value) }
            .sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }

    public func events(sourceID: String) throws -> [WorkspaceCalendarEvent] {
        let formatter = WeComCLICalendarClient.localFormatter(calendar.timeZone)
        let iso = ISO8601DateFormatter()
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions.insert(.withFractionalSeconds)
        let end = WeComCLICalendarClient.exclusiveEnd(now: now, calendar: calendar)
        let events = try schedules.filter { $0.calId == sourceID }.compactMap { schedule -> WorkspaceCalendarEvent? in
            formatter.timeZone = schedule.timezone?.value ?? calendar.timeZone
            func date(_ value: String?) -> Date? {
                guard let value else { return nil }
                return iso.date(from: value) ?? isoFractional.date(from: value) ?? formatter.date(from: value)
            }
            guard let start = date(schedule.beginTime), let finish = date(schedule.endTime), finish >= start else {
                throw WeComCLICalendarError.invalidResponse
            }
            guard start < end else { return nil }
            return WorkspaceCalendarEvent(
                title: schedule.subject ?? "", start: start, end: finish, isAllDay: schedule.isAllDay ?? false,
                url: schedule.meeting?.meetingLink.flatMap { URL(string: $0) }, location: schedule.meetingRoom?.meetingRoomName ?? schedule.location,
                notes: schedule.description, calendarName: schedule.calendarName,
                attendees: schedule.attendees?.compactMap(\.name) ?? []
            )
        }
        return WorkspaceCalendarEvent.upcoming(in: events, now: now)
    }
}

public struct WeComCLICalendarClient: Sendable {
    public let profileDirectory: URL

    public init(applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!) {
        profileDirectory = applicationSupportRoot.appendingPathComponent("Nexus/WeComCLI", isDirectory: true)
    }

    public var profileIdentity: String? {
        guard let data = try? Data(contentsOf: profileDirectory.appendingPathComponent("credentials.enc")), !data.isEmpty else {
            return nil
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func scheduleArguments(now: Date = .now, calendar: Calendar = .current) -> [String] {
        let interval = calendar.startOfDay(for: now)..<exclusiveEnd(now: now, calendar: calendar)
        return scheduleArguments(interval: interval, timeZone: calendar.timeZone)
    }

    private static func scheduleArguments(interval: Range<Date>, timeZone: TimeZone) -> [String] {
        let format = localFormatter(timeZone)
        let start = format.string(from: interval.lowerBound)
        let end = format.string(from: interval.upperBound.addingTimeInterval(-1))
        return ["calendar", "schedules", "list", "--json", #"{"begin_time":"\#(start)","end_time":"\#(end)"}"#]
    }

    fileprivate static func exclusiveEnd(now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: 7, to: today) ?? today.addingTimeInterval(7 * 86_400)
    }

    fileprivate static func localFormatter(_ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }

    public func fetch(now: Date = .now, calendar: Calendar = .current) async throws -> WeComCLICalendarAgenda {
        guard profileIdentity != nil else { throw WeComCLICalendarError.missingAuthorization }
        var environment = LocalCLIEnvironment.resolved().filter { !$0.key.hasPrefix("WECOM_CLI_") }
        environment["WECOM_CLI_CONFIG_DIR"] = profileDirectory.path
        let systemCandidates = (environment["PATH"] ?? "").split(separator: ":").map {
            URL(fileURLWithPath: String($0)).appendingPathComponent("wecom-cli")
        }
        let candidates = [profileDirectory.appendingPathComponent("wecom-cli")] + systemCandidates
        guard let binary = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw WeComCLICalendarError.missingCLI
        }
        let start = calendar.startOfDay(for: now)
        let end = Self.exclusiveEnd(now: now, calendar: calendar)
        let middle = calendar.date(byAdding: .day, value: 3, to: start) ?? start.addingTimeInterval(3 * 86_400)
        let processEnvironment = environment
        // The provider silently caps date queries at 100 results across all calendars.
        async let first = fetchPage(start..<middle)
        async let second = fetchPage(middle..<end)
        return try await first.merging(second)

        @Sendable func fetchPage(_ interval: Range<Date>) async throws -> WeComCLICalendarAgenda {
            try Task.checkCancellation()
            let arguments = Self.scheduleArguments(interval: interval, timeZone: calendar.timeZone)
            let data = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result { try Self.run(binary, arguments: arguments, environment: processEnvironment) })
                }
            }
            try Task.checkCancellation()
            let page = try WeComCLICalendarAgenda(data: data, now: now, calendar: calendar)
            guard page.reachedResponseLimit else { return page }
            let days = calendar.dateComponents([.day], from: interval.lowerBound, to: interval.upperBound).day ?? 0
            guard days > 1,
                  let split = calendar.date(byAdding: .day, value: days / 2, to: interval.lowerBound),
                  split > interval.lowerBound, split < interval.upperBound else {
                throw WeComCLICalendarError.invalidResponse
            }
            let left = try await fetchPage(interval.lowerBound..<split)
            let right = try await fetchPage(split..<interval.upperBound)
            return left.merging(right)
        }
    }

    private static func run(_ binary: URL, arguments: [String], environment: [String: String]) throws -> Data {
        let process = Process()
        let output = Pipe()
        let reader = output.fileHandleForReading
        process.executableURL = binary
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw WeComCLICalendarError.failed
        }
        try? output.fileHandleForWriting.close()
        defer {
            if process.isRunning {
                process.terminate()
                let grace = ProcessInfo.processInfo.systemUptime + 0.2
                while process.isRunning && ProcessInfo.processInfo.systemUptime < grace {
                    Thread.sleep(forTimeInterval: 0.01)
                }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
            process.waitUntilExit()
            try? reader.close()
        }

        let deadline = ProcessInfo.processInfo.systemUptime + 18
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN | POLLHUP), revents: 0)
        var data = Data()
        while ProcessInfo.processInfo.systemUptime < deadline {
            let ready = poll(&descriptor, 1, 100)
            if ready < 0 && errno != EINTR { throw WeComCLICalendarError.failed }
            guard ready > 0 else { continue }
            let chunk = reader.availableData
            if chunk.isEmpty {
                while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                    Thread.sleep(forTimeInterval: 0.01)
                }
                guard !process.isRunning else { throw WeComCLICalendarError.timedOut }
                guard process.terminationStatus == 0 else { throw WeComCLICalendarError.failed }
                return data
            }
            data.append(chunk)
            guard data.count <= 4 * 1024 * 1024 else { throw WeComCLICalendarError.invalidResponse }
        }
        throw WeComCLICalendarError.timedOut
    }
}
