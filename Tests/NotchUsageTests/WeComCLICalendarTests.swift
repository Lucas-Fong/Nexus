import Foundation
import NotchUsageCore

@MainActor
enum WeComCLICalendarTests {
    static func run() async {
        await TestCase.run("企微 CLI 扫码后验证授权，取消授权清除凭据和日程缓存") {
            let (root, client) = try authorizationFixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let qr = QRCodeCapture()
            try await client.authorize { await qr.record($0) }
            TestCase.expectEqual(await qr.wasShown, true)
            guard let identity = client.profileIdentity else { throw CocoaError(.fileNoSuchFile) }
            let store = FileWeComCalendarCredentialStore(applicationSupportRoot: root, connection: .cli)
            try store.saveAgenda([], for: identity, sourceID: "fixture", fetchedAt: .now)
            try store.saveSources([], for: identity, fetchedAt: .now)

            try client.disconnect()
            TestCase.expectNil(client.profileIdentity)
            TestCase.expectNil(try store.loadAgenda(for: identity, sourceID: "fixture"))
            TestCase.expectNil(try store.loadSources(for: identity))
            try client.disconnect()
        }

        await TestCase.run("企微 CLI 取消扫码后终止进程并丢弃临时授权") {
            let (root, client) = try authorizationFixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let qr = QRCodeCapture()
            let task = Task { try await client.authorize { await qr.record($0) } }
            for _ in 0..<100 {
                if await qr.wasShown { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            TestCase.expectEqual(await qr.wasShown, true)
            task.cancel()
            switch await task.result {
            case .success: TestCase.expectEqual("authorized", "cancelled")
            case .failure(let error): TestCase.expectEqual(error is CancellationError, true)
            }
            TestCase.expectNil(client.profileIdentity)
            let directory = root.appendingPathComponent("Nexus")
            let remaining = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            TestCase.expectEqual(remaining.filter { $0.hasPrefix(".wecom-authorize-") }, [])
        }

        TestCase.run("企微 CLI 的自动刷新至少间隔 15 分钟，手动刷新可以提前") {
            let lastRequest = Date(timeIntervalSince1970: 1_800_000_000)
            TestCase.expectEqual(WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: nil, now: lastRequest), true)
            TestCase.expectEqual(WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: lastRequest, now: lastRequest + 60), false)
            TestCase.expectEqual(WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: lastRequest, now: lastRequest + 899), false)
            TestCase.expectEqual(WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: lastRequest, now: lastRequest + 900), true)
            TestCase.expectEqual(WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: lastRequest, now: lastRequest + 60, force: true), true)
        }

        TestCase.run("企微 CLI 只保留所选日历本的未结束日程并区分周期场次") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-09T06:00:00Z", strategy: .iso8601)
            let payload = Data(#"""
                {"schedule_list_count":5,"schedule_list":[
                  {"schedule_id":"shared","cal_id":"other","calendar_name":"同名日历","subject":"别的日历","begin_time":"2026-12-10 14:00:00","end_time":"2026-12-10 15:00:00"},
                  {"schedule_id":"past","cal_id":"selected","calendar_name":"同名日历","subject":"已结束","begin_time":"2026-12-09 11:00:00","end_time":"2026-12-09 13:00:00"},
                  {"schedule_id":"repeat","cal_id":"selected","calendar_name":"同名日历","subject":"周会","begin_time":"2026-12-10 15:00:00","end_time":"2026-12-10 17:00:00","meeting_room":{"meeting_room_name":"测试会议室"}},
                  {"schedule_id":"repeat","cal_id":"selected","calendar_name":"同名日历","subject":"周会","begin_time":"2026-12-11T07:00:00Z","end_time":"2026-12-11T09:00:00Z"},
                  {"schedule_id":"today","cal_id":"selected","calendar_name":"同名日历","subject":"进行中","begin_time":"2026-12-09 13:30:00","end_time":"2026-12-09 15:00:00"}
                ]}
                """#.utf8)
            let agenda = try WeComCLICalendarAgenda(data: payload, now: now, calendar: calendar)
            TestCase.expectEqual(agenda.sources.map(\.id).sorted(), ["other", "selected"])
            let events = try agenda.events(sourceID: "selected")
            TestCase.expectEqual(events.map(\.title), ["进行中", "周会", "周会"])
            TestCase.expectEqual(events[1].location, "测试会议室")
            TestCase.expectEqual(calendar.component(.hour, from: events[2].start), 15)
            TestCase.expectEqual(calendar.component(.day, from: events[2].start), 11)
        }

        TestCase.run("企微 CLI 不把失败、截断或选中日历损坏当成清空日程") {
            let samples = [
                #"{"error":{"code":853004}}"#,
                #"{"schedule_list_count":3,"schedule_list":[]}"#,
                #"{"schedule_list":[{"cal_id":"selected","subject":"有错误的会议","begin_time":"invalid","end_time":"2026-12-11 09:00:00"}]}"#
            ]
            for sample in samples {
                let recovered = try? WeComCLICalendarAgenda(data: Data(sample.utf8)).events(sourceID: "selected")
                TestCase.expectEqual(recovered == nil, true)
            }
            let empty = try WeComCLICalendarAgenda(data: Data(#"{"schedule_list":[],"schedule_list_count":0}"#.utf8))
            TestCase.expectEqual(try empty.events(sourceID: "selected").isEmpty, true)
        }

        TestCase.run("企微 CLI 识别真实返回上限，忽略无效会议链接") {
            let row: [String: Any] = [
                "cal_id": "fixture", "calendar_name": "工作日历", "subject": "会议",
                "begin_time": "2026-12-10 13:30:00", "end_time": "2026-12-10 15:00:00",
                "meeting": ["meeting_link": "https://["]
            ]
            let full = try JSONSerialization.data(withJSONObject: [
                "schedule_list": Array(repeating: row, count: 100), "schedule_list_count": 100
            ])
            let now = try Date("2026-12-09T06:00:00Z", strategy: .iso8601)
            let agenda = try WeComCLICalendarAgenda(data: full, now: now)
            TestCase.expectEqual(agenda.reachedResponseLimit, true)
            TestCase.expectEqual(try agenda.events(sourceID: "fixture").first?.url == nil, true)
        }

        TestCase.run("企微 CLI 只请求今天起的七个日历日") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            let now = try Date("2026-12-09T06:00:00Z", strategy: .iso8601)
            let args = WeComCLICalendarClient.scheduleArguments(now: now, calendar: calendar)
            TestCase.expectEqual(Array(args.prefix(4)), ["calendar", "schedules", "list", "--json"])
            let query = try JSONDecoder().decode([String: String].self, from: Data(args[4].utf8))
            TestCase.expectEqual(query["begin_time"], "2026-12-09 00:00:00")
            TestCase.expectEqual(query["end_time"], "2026-12-15 23:59:59")
        }
    }

    private static func authorizationFixture() throws -> (URL, WeComCLICalendarClient) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let binary = root.appendingPathComponent("wecom-cli")
        let script = #"""
            #!/bin/sh
            set -eu
            if [ "$2" = "show" ]; then
                test "$3" = "--status"
                test -f "$WECOM_CLI_CONFIG_DIR/credentials.enc"
                printf 'authorized\n'
                exit
            fi
            test "$*" = "auth init --noninteractive --no-browser --output-qrcode $6"
            test "$PWD" != "$WECOM_CLI_CONFIG_DIR"
            printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==' | /usr/bin/base64 -D > "$6"
            /bin/sleep 1
            printf 'fixture' > "$WECOM_CLI_CONFIG_DIR/credentials.enc"
            """#
        try Data(script.utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        return (root, WeComCLICalendarClient(applicationSupportRoot: root, executableURL: binary))
    }
}

private actor QRCodeCapture {
    private(set) var wasShown = false

    func record(_ data: Data) { wasShown = !data.isEmpty }
}
