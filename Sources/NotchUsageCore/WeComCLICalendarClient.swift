import CryptoKit
import Darwin
import Foundation
import Security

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
    case authorizationFailed, alreadyAuthorized, disconnectFailed

    public var errorDescription: String? {
        switch self {
        case .missingCLI: "未找到企业微信 CLI。"
        case .missingAuthorization: "请先为 Nexus 配置企业微信 CLI 授权。"
        case .failed: "企业微信 CLI 查询失败，请检查日程权限是否到期。"
        case .timedOut: "企业微信 CLI 查询超时，稍后重试。"
        case .invalidResponse: "企微返回的日程数据不完整，稍后重试。"
        case .authorizationFailed: "企微扫码授权未完成，请检查网络后重新获取二维码。"
        case .alreadyAuthorized: "Nexus 已连接企微日历。换账号前，请先取消授权。"
        case .disconnectFailed: "未能清理 Nexus 保存的企微授权或日程缓存，请重试。"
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
        // Status values can vary by CLI version. An unfamiliar field must not
        // invalidate the entire week, or be interpreted as an explicit decline.
        struct Value: Decodable, Sendable {
            let text: String

            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let string = try? value.decode(String.self) {
                    text = string.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                } else if let number = try? value.decode(Int.self) {
                    text = String(number)
                } else {
                    text = (try? value.decode(Bool.self)) == true ? "TRUE" : ""
                }
            }

            var isTrue: Bool { text == "TRUE" || text == "1" }
            var isCancelled: Bool { text == "CANCELLED" || text == "CANCELED" }
            var participation: WorkspaceCalendarEvent.ParticipationStatus {
                WorkspaceCalendarEvent.normalizedParticipationStatus(text)
            }

            // Only response_status uses the WeCom attendee response codes.
            var response: WorkspaceCalendarEvent.ParticipationStatus {
                switch text {
                case "0": .needsAction
                case "1": .tentative
                case "2": .accepted
                case "3": .declined
                default: participation
                }
            }
        }

        struct Attendee: Decodable, Sendable {
            let name: String?
            let isSelf: Value?
            let isCurrentUser: Value?
            let isMe: Value?
            let responseStatus: Value?
            let participationStatus: Value?
            let partstat: Value?
            let status: Value?

            var ownResponse: WorkspaceCalendarEvent.ParticipationStatus? {
                guard isSelf?.isTrue == true || isCurrentUser?.isTrue == true || isMe?.isTrue == true else { return nil }
                let response = responseStatus?.response ?? participationStatus?.participation
                return response ?? partstat?.participation ?? status?.participation ?? .needsAction
            }
        }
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
        let responseStatus: Value?
        let participationStatus: Value?
        let partstat: Value?
        let status: Value?
        let scheduleStatus: Value?
        let isCanceled: Value?
        let isCancelled: Value?

        var cancelled: Bool {
            isCanceled?.isTrue == true || isCancelled?.isTrue == true
                || status?.isCancelled == true || scheduleStatus?.isCancelled == true
        }

        var ownResponse: WorkspaceCalendarEvent.ParticipationStatus? {
            var replies = attendees?.compactMap(\.ownResponse) ?? []
            if let response = responseStatus?.response ?? participationStatus?.participation ?? partstat?.participation {
                replies.append(response)
            }
            return WorkspaceCalendarEvent.ownParticipationStatus(replies)
        }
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
            if let id = schedule.calId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty,
               let name = schedule.calendarName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                names[id] = name
            }
        }
        return names.map { WeComCalendarSource(id: $0.key, title: $0.value) }
            .sorted { ($0.title, $0.id) < ($1.title, $1.id) }
    }

    public func events(sourceID: String, knownSources: [WeComCalendarSource] = []) throws -> [WorkspaceCalendarEvent] {
        guard !sourceID.isEmpty else { return [] }
        let calendars = Dictionary((knownSources + sources).map { ($0.id, $0.title) },
                                   uniquingKeysWith: { _, latest in latest })
        let formatter = WeComCLICalendarClient.localFormatter(calendar.timeZone)
        let iso = ISO8601DateFormatter()
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions.insert(.withFractionalSeconds)
        let end = WeComCLICalendarClient.exclusiveEnd(now: now, calendar: calendar)
        let events = try schedules.filter { schedule in
            guard !schedule.cancelled else { return false }
            let calendarID = schedule.calId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !calendarID.isEmpty { return calendarID == sourceID }
            // Some pending invitations only carry a calendar name. A matching
            // name must identify the selected calendar unambiguously.
            guard let name = schedule.calendarName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
                return calendars.keys.allSatisfy { $0 == sourceID }
            }
            return calendars[sourceID] == name && !calendars.contains { $0.key != sourceID && $0.value == name }
        }.compactMap { schedule -> WorkspaceCalendarEvent? in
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
                attendees: schedule.attendees?.compactMap(\.name) ?? [], participationStatus: schedule.ownResponse
            )
        }
        return WorkspaceCalendarEvent.upcoming(in: events, now: now)
    }
}

public struct WeComCLICalendarClient: Sendable {
    public let profileDirectory: URL
    private let applicationSupportRoot: URL
    private let executableURL: URL?

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        executableURL: URL? = Bundle.main.url(forAuxiliaryExecutable: "wecom-cli")
    ) {
        self.applicationSupportRoot = applicationSupportRoot
        self.executableURL = executableURL
        profileDirectory = NexusEdition.current.dataDirectory(in: applicationSupportRoot)
            .appendingPathComponent("WeComCLI", isDirectory: true)
    }

    public var profileIdentity: String? {
        let credentials = profileDirectory.appendingPathComponent("credentials.enc")
        var metadata = stat()
        guard Self.isPrivateDirectory(profileDirectory),
              lstat(credentials.path, &metadata) == 0, metadata.st_uid == getuid(),
              metadata.st_mode & S_IFMT == S_IFREG, metadata.st_mode & 0o077 == 0,
              (1...1_048_576).contains(metadata.st_size),
              let data = try? Data(contentsOf: credentials), !data.isEmpty else {
            return nil
        }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public var hasSavedAuthorization: Bool {
        var metadata = stat()
        return Self.isPrivateDirectory(profileDirectory)
            && lstat(profileDirectory.appendingPathComponent("credentials.enc").path, &metadata) == 0
    }

    public func authorize(onQRCode: @escaping @Sendable (Data) async -> Void) async throws {
        guard !hasSavedAuthorization else { throw WeComCLICalendarError.alreadyAuthorized }
        let files = FileManager.default
        let pending = profileDirectory.deletingLastPathComponent()
            .appendingPathComponent(".wecom-authorize-\(UUID().uuidString)", isDirectory: true)
        let pendingProfile = pending.appendingPathComponent("profile", isDirectory: true)
        let environment = commandEnvironment(profile: pendingProfile)
        let binary = try locateExecutable(environment: environment)
        try Self.createPrivateDirectory(at: pending.deletingLastPathComponent())
        try Self.createPrivateDirectory(at: pending)
        defer {
            try? files.removeItem(at: pending)
            Self.removeCLIKeychainEntry(for: pendingProfile)
        }
        // The CLI protects its configuration directory from workspace file output.
        try Self.createPrivateDirectory(at: pendingProfile)

        // Provide a fresh key to the CLI so authorization uses this profile's key, even on retries.
        let keyFile = pendingProfile.appendingPathComponent(".encryption_key")
        let randomKey = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedData() }
        try randomKey.write(to: keyFile, options: .withoutOverwriting)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)

        do {
            try await withThrowingTaskGroup(of: Bool.self) { group in
                group.addTask {
                    _ = try await Self.runAsync(
                        binary, arguments: ["auth", "init", "--noninteractive", "--no-browser", "--output-qrcode", "qrcode.png"],
                        environment: environment, workingDirectory: pending, timeout: 315
                    )
                    return true
                }
                group.addTask {
                    let url = pending.appendingPathComponent("qrcode.png")
                    while !Task.isCancelled {
                        if let image = Self.readQRCode(at: url) {
                            await onQRCode(image)
                            break
                        }
                        try await Task.sleep(for: .milliseconds(150))
                    }
                    return false
                }
                while let completed = try await group.next(), !completed {}
                group.cancelAll()
            }
            try Task.checkCancellation()
            let status = try await Self.runAsync(binary, arguments: ["auth", "show", "--status"], environment: environment)
            guard String(decoding: status, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "authorized" else {
                throw WeComCLICalendarError.authorizationFailed
            }
            try Task.checkCancellation()
            try installCredentials(from: pendingProfile)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as WeComCLICalendarError where error == .alreadyAuthorized {
            throw error
        } catch {
            throw WeComCLICalendarError.authorizationFailed
        }
    }

    private func installCredentials(from pending: URL) throws {
        let files = FileManager.default
        let credentials = pending.appendingPathComponent("credentials.enc")
        guard !hasSavedAuthorization else { throw WeComCLICalendarError.alreadyAuthorized }
        guard files.fileExists(atPath: credentials.path) else { throw WeComCLICalendarError.authorizationFailed }
        try Self.createPrivateDirectory(at: profileDirectory)
        for name in [".encryption_key", "credentials.enc"] {
            let source = pending.appendingPathComponent(name)
            let destination = profileDirectory.appendingPathComponent(name)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
            guard rename(source.path, destination.path) == 0 else { throw WeComCLICalendarError.authorizationFailed }
        }
    }

    public func disconnect() throws {
        do {
            try FileWeComCalendarCredentialStore(applicationSupportRoot: applicationSupportRoot, connection: .cli).clearSnapshots()
            var metadata = stat()
            if lstat(profileDirectory.path, &metadata) != 0, errno == ENOENT { return }
            guard Self.isPrivateDirectory(profileDirectory) else { throw WeComCLICalendarError.disconnectFailed }
            // A legacy CLI can migrate these files back into credentials.enc if left behind.
            for name in ["bot.enc", "token.enc", "credentials.enc", ".encryption_key"] {
                let file = profileDirectory.appendingPathComponent(name)
                if unlink(file.path) != 0 && errno != ENOENT { throw WeComCLICalendarError.disconnectFailed }
            }
            Self.removeCLIKeychainEntry(for: profileDirectory)
        } catch {
            throw WeComCLICalendarError.disconnectFailed
        }
    }

    private static func readQRCode(at url: URL) -> Data? {
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
              (12...524_288).contains(metadata.st_size),
              let data = try? Data(contentsOf: url),
              data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
              data.suffix(8).elementsEqual([0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82]) else { return nil }
        return data
    }

    private static func createPrivateDirectory(at url: URL) throws {
        guard mkdir(url.path, 0o700) == 0 || errno == EEXIST, isPrivateDirectory(url) else {
            throw WeComCLICalendarError.authorizationFailed
        }
    }

    private static func isPrivateDirectory(_ url: URL) -> Bool {
        var metadata = stat()
        return lstat(url.path, &metadata) == 0 && metadata.st_uid == getuid()
            && metadata.st_mode & S_IFMT == S_IFDIR && metadata.st_mode & 0o077 == 0
    }

    private static func removeCLIKeychainEntry(for profile: URL) {
        // This is the vendor's account name for exactly this Nexus profile, never a global CLI account.
        let digest = SHA256.hash(data: Data(profile.standardizedFileURL.path.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let query = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "wecom-cli",
            kSecAttrAccount: "encryption-key:\(digest)"
        ] as CFDictionary
        SecItemDelete(query)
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
        let environment = commandEnvironment(profile: profileDirectory)
        let binary = try locateExecutable(environment: environment)
        let start = calendar.startOfDay(for: now)
        let end = Self.exclusiveEnd(now: now, calendar: calendar)
        let middle = calendar.date(byAdding: .day, value: 3, to: start) ?? start.addingTimeInterval(3 * 86_400)
        // The provider silently caps date queries at 100 results across all calendars.
        async let first = fetchPage(start..<middle)
        async let second = fetchPage(middle..<end)
        return try await first.merging(second)

        @Sendable func fetchPage(_ interval: Range<Date>) async throws -> WeComCLICalendarAgenda {
            try Task.checkCancellation()
            let arguments = Self.scheduleArguments(interval: interval, timeZone: calendar.timeZone)
            let data = try await Self.runAsync(binary, arguments: arguments, environment: environment)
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

    private func commandEnvironment(profile: URL) -> [String: String] {
        var environment = LocalCLIEnvironment.resolved().filter { !$0.key.hasPrefix("WECOM_CLI_") }
        environment["WECOM_CLI_CONFIG_DIR"] = profile.path
        return environment
    }

    private func locateExecutable(environment: [String: String]) throws -> URL {
        let systemCandidates = (environment["PATH"] ?? "").split(separator: ":").map {
            URL(fileURLWithPath: String($0)).appendingPathComponent("wecom-cli")
        }
        let candidates = [executableURL, profileDirectory.appendingPathComponent("wecom-cli")].compactMap { $0 } + systemCandidates
        guard let binary = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw WeComCLICalendarError.missingCLI
        }
        return binary
    }

    private static func runAsync(
        _ binary: URL, arguments: [String], environment: [String: String], workingDirectory: URL? = nil, timeout: TimeInterval = 18
    ) async throws -> Data {
        let worker = Task.detached(priority: .utility) {
            try run(binary, arguments: arguments, environment: environment, workingDirectory: workingDirectory, timeout: timeout)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func run(
        _ binary: URL, arguments: [String], environment: [String: String], workingDirectory: URL?, timeout: TimeInterval
    ) throws -> Data {
        try Task.checkCancellation()
        let process = Process()
        let output = Pipe()
        let reader = output.fileHandleForReading
        process.executableURL = binary
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = workingDirectory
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

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN | POLLHUP), revents: 0)
        var data = Data()
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            let ready = poll(&descriptor, 1, 100)
            if ready < 0 && errno != EINTR { throw WeComCLICalendarError.failed }
            guard ready > 0 else { continue }
            let chunk = reader.availableData
            if chunk.isEmpty {
                while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                    try Task.checkCancellation()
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
