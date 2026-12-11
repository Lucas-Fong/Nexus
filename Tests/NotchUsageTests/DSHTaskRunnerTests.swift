import Foundation
import NotchUsageCore

@MainActor
enum DSHTaskRunnerTests {
    static func run() async {
        TestCase.run("DSH 将可读取附件精确加入本轮任务，并拒绝已经删除的文件") {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("DSH 附件 \(UUID().uuidString).txt")
            try Data("fixture".utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            TestCase.expectEqual(try DSHChatAttachments.task(prompt: "核对内容", files: []), "核对内容")
            let task = try DSHChatAttachments.task(prompt: "核对内容", files: [file, file])
            let paths = try JSONDecoder().decode([String].self, from: Data(task.split(separator: "\n").last!.utf8))
            TestCase.expectEqual(paths, [file.path])
            try FileManager.default.removeItem(at: file)
            TestCase.expectEqual((try? DSHChatAttachments.task(prompt: "核对内容", files: [file])) == nil, true)
        }

        TestCase.run("DSH 配置会将 profile、JSON 模式和附加参数置于任务之前") {
            var configuration = DSHConfiguration(profile: "headless")
            configuration.extraArguments = "--patch /tmp/dsh.yml"

            TestCase.expectEqual(
                configuration.arguments(task: "运行测试"),
                ["--profile", "headless", "--json", "--patch", "/tmp/dsh.yml", "运行测试"]
            )
        }
        TestCase.run("DSH 仅在环境未提供密钥时从本地文件注入") {
            let keyURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("NexusDSHKey-\(UUID().uuidString)")
            try? "  sk-local-key\n".write(to: keyURL, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: keyURL) }

            let configuration = DSHConfiguration(apiKeyFile: keyURL.path)
            TestCase.expectEqual(
                configuration.environment(base: [:])["DEEPSEEK_API_KEY"],
                "sk-local-key"
            )
            TestCase.expectEqual(
                configuration.environment(base: ["DEEPSEEK_API_KEY": "env-key"])["DEEPSEEK_API_KEY"],
                "env-key"
            )
        }
        TestCase.run("DSH 可将配置中输入的 API Key 以私有权限写入本地文件") {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("NexusDSHKeySave-\(UUID().uuidString)", isDirectory: true)
            let keyURL = directory.appendingPathComponent("deepseek-api-key")
            defer { try? FileManager.default.removeItem(at: directory) }

            let configuration = DSHConfiguration(apiKeyFile: keyURL.path)
            try? configuration.saveAPIKey("  sk-local-key\n")

            TestCase.expectEqual(
                configuration.environment(base: [:])["DEEPSEEK_API_KEY"],
                "sk-local-key"
            )
            let permissions = (try? FileManager.default.attributesOfItem(atPath: keyURL.path)[.posixPermissions] as? NSNumber)?.intValue
            TestCase.expectEqual(permissions, 0o600)
        }
        TestCase.run("DSH provider 缺少 API Key 时显示配置引导") {
            TestCase.expectEqual(
                DSHErrorPresentation.message(for: "llm-deepseek: no API key for provider route 'deepseek-official'"),
                "DSH 未获得 DeepSeek API Key。请在 Harness 的模型设置保存，或在 Nexus 的 DeepSeek Harness 设置补充。"
            )
        }
        TestCase.run("DSH 默认工作目录跟随当前 DSH 工作区") {
            let workspaceState = Data(#"""
            {
              "global": { "defaultWorkspaceId": "active" },
              "tables": {
                "workspaces": {
                  "active": { "path": "/Users/tester/Documents/dsh/default-workspace" }
                }
              }
            }
            """#.utf8)
            let activeWorkspace = DSHWorkspaceLocator.defaultWorkspacePath(data: workspaceState)

            TestCase.expectEqual(activeWorkspace, "/Users/tester/Documents/dsh/default-workspace")
            TestCase.expectEqual(
                DSHWorkspaceLocator.resolvedWorkingDirectory(
                    configuredPath: "/Users/tester",
                    homeDirectory: "/Users/tester",
                    detectedWorkspace: activeWorkspace
                ),
                "/Users/tester/Documents/dsh/default-workspace"
            )
        }
        TestCase.run("DSH 状态点以已配置的 CLI 与 API Key 为准，桌面控制权限不影响连接") {
            TestCase.expectEqual(
                DSHDesktopDispatchPresentation.connectionStatus(
                    hasConfiguredDSH: true,
                    latestOutcome: nil
                ).indicator,
                .green
            )
            TestCase.expectEqual(
                DSHDesktopDispatchPresentation.connectionStatus(
                    hasConfiguredDSH: true,
                    latestOutcome: .modelNotReady
                ).indicator,
                .yellow
            )
            TestCase.expectEqual(
                DSHDesktopDispatchPresentation.connectionStatus(
                    hasConfiguredDSH: false,
                    latestOutcome: .modelNotReady
                ).indicator,
                .neutral
            )
            TestCase.expectEqual(DSHStatusIndicator.diameter, 8)
        }
        TestCase.run("DSH 桌面直投仅在消息实际交给桌面端时显示绿色") {
            TestCase.expectEqual(
                DSHDesktopDispatchPresentation.status(for: .delivered),
                .completed
            )
            TestCase.expectEqual(
                DSHDesktopDispatchPresentation.message(for: .delivered),
                "已投递至 DSH"
            )
            TestCase.expectEqual(
                DSHDesktopDispatchPresentation.status(for: .accessibilityPermissionRequired),
                .warning
            )
            TestCase.expectEqual(
                DSHDesktopDispatchPresentation.message(for: .modelNotReady),
                "DSH 尚未选择模型，无法发送"
            )
            TestCase.expectEqual(
                DSHDesktopDispatchPresentation.message(for: .composerUnavailable),
                "DSH 消息输入区未接受自动输入"
            )
        }
        await TestCase.run("在 DSH 中继续时只查找原会话，列表过期后刷新一次") {
            let id = "session-d6d02721-1e4c-4716-a6bc-2b1ac8823726"
            let automation = FakeDSHDesktopAutomation()
            automation.sessionSearchResults = [.missing, .opened]
            let outcome = await DSHDesktopTaskDispatcher(automation: automation).openExistingSession(id)
            TestCase.expectEqual(outcome, .opened)
            TestCase.expectEqual(automation.calls, ["trusted", "running", "activate", "session:\(id)", "refresh", "session:\(id)"])
        }
        await TestCase.run("DSH 会话搜索结果不唯一时不会刷新或打开其他会话") {
            let id = "session-d6d02721-1e4c-4716-a6bc-2b1ac8823726"
            let automation = FakeDSHDesktopAutomation()
            automation.sessionSearchResults = [.unavailable]
            let outcome = await DSHDesktopTaskDispatcher(automation: automation).openExistingSession(id)
            TestCase.expectEqual(outcome, .searchUnavailable)
            TestCase.expectEqual(automation.calls, ["trusted", "running", "activate", "session:\(id)"])
        }
        TestCase.run("DSH 桌面控件同时兼容中英文无障碍标签") {
            TestCase.expectEqual(DSHDesktopAccessibilityLabels.isNewSession("新建会话"), true)
            TestCase.expectEqual(DSHDesktopAccessibilityLabels.isNewSession("New Session"), true)
            TestCase.expectEqual(DSHDesktopAccessibilityLabels.isComposer("发消息或创建任务, / 调用指令, @ 文件或对话"), true)
            TestCase.expectEqual(DSHDesktopAccessibilityLabels.isComposer("Message or create a task"), true)
            TestCase.expectEqual(DSHDesktopAccessibilityLabels.isSend("发送消息"), true)
            TestCase.expectEqual(DSHDesktopAccessibilityLabels.isSend("Send message"), true)
        }
        await TestCase.run("DSH 仅在桌面端实际新建会话并按下发送后报告投递成功") {
            let automation = FakeDSHDesktopAutomation()
            let dispatcher = DSHDesktopTaskDispatcher(automation: automation)

            let outcome = await dispatcher.dispatch(task: "请在 DSH 中可见")

            TestCase.expectEqual(outcome, .delivered)
            TestCase.expectEqual(
                automation.calls,
                ["trusted", "running", "activate", "new", "composer:请在 DSH 中可见", "send-enabled", "send"]
            )
        }
        await TestCase.run("DSH 桌面投递缺少辅助功能授权时绝不尝试创建后台会话") {
            let automation = FakeDSHDesktopAutomation(isTrusted: false)
            let dispatcher = DSHDesktopTaskDispatcher(automation: automation)

            let outcome = await dispatcher.dispatch(task: "不应投递")

            TestCase.expectEqual(outcome, .accessibilityPermissionRequired)
            TestCase.expectEqual(automation.calls, ["trusted"])
        }
        await TestCase.run("DSH 发送按钮不可用时如实提示模型未就绪") {
            let automation = FakeDSHDesktopAutomation(isSendEnabled: false)
            let dispatcher = DSHDesktopTaskDispatcher(automation: automation)

            let outcome = await dispatcher.dispatch(task: "等待模型")

            TestCase.expectEqual(outcome, .modelNotReady)
            TestCase.expectEqual(
                automation.calls,
                ["trusted", "running", "activate", "new", "composer:等待模型", "send-enabled"]
            )
        }
        TestCase.run("DSH 连接入口如实区分未配置、待补密钥与已连接") {
            TestCase.expectEqual(
                DSHConnectionState.resolve(hasExecutable: false, hasAPIKey: false),
                .unconfigured
            )
            TestCase.expectEqual(
                DSHConnectionState.resolve(hasExecutable: true, hasAPIKey: false),
                .needsAPIKey
            )
            TestCase.expectEqual(
                DSHConnectionState.resolve(hasExecutable: true, hasAPIKey: true),
                .connected
            )
            TestCase.expectEqual(DSHConnectionState.needsAPIKey.title, "需要 API Key")
            TestCase.expectEqual(DSHConnectionState.connected.detail, "DSH CLI 与 DeepSeek API Key 已配置。")
        }
        TestCase.run("DSH 新会话会被显式登记至当前工作区") {
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("NexusDSHWorkspace-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: file) }
            let state = """
            {
              "global": { "defaultWorkspaceId": "active" },
              "tables": {
                "workspaces": {
                  "active": {
                    "path": "/Users/tester/Documents/dsh/default-workspace",
                    "sessionIds": ["session-existing"],
                    "updatedAt": "2026-01-01T00:00:00.000Z"
                  }
                },
                "untouched": { "enabled": true }
              }
            }
            """
            try? state.write(to: file, atomically: true, encoding: .utf8)

            let result = try? DSHWorkspaceSessionRegistry.register(
                sessionID: "session-new",
                workspacePath: "/Users/tester/Documents/dsh/default-workspace",
                statePath: file.path
            )

            TestCase.expectEqual(result, DSHWorkspaceSessionRegistration.attached)
            let registered = try? Data(contentsOf: file)
            let object = registered.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let tables = object?["tables"] as? [String: Any]
            let workspaces = tables?["workspaces"] as? [String: Any]
            let active = workspaces?["active"] as? [String: Any]
            TestCase.expectEqual(active?["sessionIds"] as? [String], ["session-existing", "session-new"])
            TestCase.expectEqual((tables?["untouched"] as? [String: Any])?["enabled"] as? Bool, true)
        }
        TestCase.run("DSH 可执行文件定位优先使用显式环境变量") {
            TestCase.expectEqual(
                DSHExecutableLocator.preferredPath(
                    environment: ["DSH_BIN": "/custom/dsh"],
                    candidates: ["/opt/homebrew/bin/dsh"],
                    isExecutable: { $0 == "/custom/dsh" }
                ),
                "/custom/dsh"
            )
        }
        TestCase.run("DSH 配置在本机设置中往返且不包含 API Key 内容") {
            let suiteName = "dsh.tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let expected = DSHConfiguration(
                executablePath: "/usr/local/bin/dsh",
                profile: "workspace",
                workingDirectory: "/tmp/dsh-workspace",
                apiKeyFile: "/tmp/deepseek-api-key",
                extraArguments: "--patch /tmp/profile.yml"
            )

            DSHConfigurationStore.save(expected, to: defaults)

            TestCase.expectEqual(DSHConfigurationStore.load(from: defaults), expected)
            TestCase.expectEqual(
                String(data: defaults.data(forKey: DSHConfigurationStore.key) ?? Data(), encoding: .utf8)?.contains("sk-"),
                false
            )
        }
        TestCase.run("DSH 流解析器识别会话、文本与完成事件") {
            TestCase.expectEqual(
                DSHStreamParser.parse(line: #"{"type":"session","sessionId":"session-1"}"#),
                .session(id: "session-1")
            )
            TestCase.expectEqual(
                DSHStreamParser.parse(line: #"{"type":"text","text":"处理中"}"#),
                .text("处理中")
            )
            TestCase.expectEqual(
                DSHStreamParser.parse(line: #"{"type":"final","text":"完成","reason":{"kind":"completed"}}"#),
                .final(text: "完成", ok: true, error: nil)
            )
        }
        await TestCase.run("DSH 任务执行器传入任务并回传完成事件") {
            try await runnerPassesTaskAndEmitsFinalEvent()
        }
        await TestCase.run("DSH 背景对话使用 Harness 自身的凭证，并传入同一个会话 ID") {
            try await runnerResumesWithoutNexusKey()
        }
        await TestCase.run("DSH 进程未返回终态时不能被标记为完成") {
            try await runnerWithoutFinalEventIsNotSuccessful()
        }
    }

    private static func runnerPassesTaskAndEmitsFinalEvent() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NexusDSHTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let script = directory.appendingPathComponent("dsh")
        let keyFile = directory.appendingPathComponent("deepseek-api-key")
        let source = """
        #!/bin/sh
        [ "$1" = "--profile" ] || exit 11
        [ "$2" = "headless" ] || exit 12
        [ "$3" = "--json" ] || exit 13
        [ "$4" = "测试 DSH" ] || exit 14
        printf '%s\\n' '{"type":"session","sessionId":"test-session"}'
        printf '%s\\n' '{"type":"text","text":"收到"}'
        printf '%s\\n' '{"type":"final","text":"完成","reason":{"kind":"completed"}}'
        """
        try source.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try "sk-test-key".write(to: keyFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)

        let events = DSHEventBox()
        let runner = DSHTaskRunner()
        let configuration = DSHConfiguration(
            executablePath: script.path,
            profile: "headless",
            workingDirectory: directory.path,
            apiKeyFile: keyFile.path,
            extraArguments: ""
        )

        try runner.run(task: "测试 DSH", configuration: configuration) { event in
            events.append(event)
        }

        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, !events.containsFinal {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        runner.cancel()

        TestCase.expectEqual(events.values.contains(.session(id: "test-session")), true)
        TestCase.expectEqual(events.values.contains(.text("收到")), true)
        TestCase.expectEqual(events.values.contains(.final(text: "完成", ok: true, error: nil)), true)
    }

    private static func runnerResumesWithoutNexusKey() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NexusDSHResume-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let script = directory.appendingPathComponent("dsh")
        let source = """
        #!/bin/sh
        [ "$1" = "--profile" ] && [ "$2" = "headless" ] && [ "$3" = "--patch" ] || exit 11
        /usr/bin/grep -qx -- '- id: credentials' "$4" || exit 12
        /usr/bin/grep -qx -- '  disabled: false' "$4" || exit 13
        shift 4
        [ "$*" = "--json --permission-mode read-only --approval-policy never --session-id session-test -- --继续" ] || exit 14
        printf '%s\\n' '{"type":"session","sessionId":"session-test"}'
        printf '%s\\n' '{"type":"text","delta":"继续"}'
        printf '%s\\n' '{"type":"final","text":"继续完成","reason":{"kind":"completed"}}'
        """
        try source.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let events = DSHEventBox()
        let runner = DSHTaskRunner()
        defer { runner.cancel() }
        try runner.run(
            task: "--继续",
            configuration: DSHConfiguration(executablePath: script.path, workingDirectory: directory.path, apiKeyFile: ""),
            permissionMode: .readOnly,
            sessionID: "session-test",
            useHarnessCredentials: true
        ) { event in
            events.append(event)
        }

        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, !events.containsFinal {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        TestCase.expectEqual(events.values, [
            .session(id: "session-test"),
            .text("继续"),
            .final(text: "继续完成", ok: true, error: nil)
        ])
    }

    private static func runnerWithoutFinalEventIsNotSuccessful() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NexusDSHNoFinal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let script = directory.appendingPathComponent("dsh")
        let keyFile = directory.appendingPathComponent("deepseek-api-key")
        try "#!/bin/sh\nexit 0\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try "sk-test-key".write(to: keyFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)

        let events = DSHEventBox()
        let runner = DSHTaskRunner()
        try runner.run(
            task: "测试 DSH",
            configuration: DSHConfiguration(
                executablePath: script.path,
                profile: "headless",
                workingDirectory: directory.path,
                apiKeyFile: keyFile.path
            )
        ) { event in
            events.append(event)
        }

        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, !events.containsFinal {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        runner.cancel()

        TestCase.expectEqual(
            events.values.contains(.final(text: "", ok: false, error: "DSH 未返回任务终态")),
            true
        )
    }
}

@MainActor
private final class FakeDSHDesktopAutomation: DSHDesktopAutomation {
    var isTrusted: Bool
    var isRunning: Bool
    var launchSucceeds: Bool
    var sendEnabled: Bool
    var calls: [String] = []
    var sessionSearchResults: [DSHDesktopSessionSearch] = []

    init(
        isTrusted: Bool = true,
        isRunning: Bool = true,
        launchSucceeds: Bool = true,
        isSendEnabled: Bool = true
    ) {
        self.isTrusted = isTrusted
        self.isRunning = isRunning
        self.launchSucceeds = launchSucceeds
        self.sendEnabled = isSendEnabled
    }

    func isAccessibilityTrusted() -> Bool {
        calls.append("trusted")
        return isTrusted
    }

    func isDesktopRunning() -> Bool {
        calls.append("running")
        return isRunning
    }

    func launchDesktop() -> Bool {
        calls.append("launch")
        return launchSucceeds
    }

    func waitForDesktopReady() async -> Bool {
        calls.append("wait-desktop")
        return launchSucceeds
    }

    func activateDesktop() -> Bool {
        calls.append("activate")
        return true
    }

    func findAndOpenSession(_ id: String) async -> DSHDesktopSessionSearch {
        calls.append("session:\(id)")
        return sessionSearchResults.isEmpty ? .unavailable : sessionSearchResults.removeFirst()
    }

    func refreshDesktopSessionList() async -> Bool {
        calls.append("refresh")
        return true
    }

    func createNewSession() async -> Bool {
        calls.append("new")
        return true
    }

    func setComposerText(_ text: String) async -> Bool {
        calls.append("composer:\(text)")
        return true
    }

    func isSendEnabled() -> Bool {
        calls.append("send-enabled")
        return sendEnabled
    }

    func sendMessage() -> Bool {
        calls.append("send")
        return true
    }
}

private final class DSHEventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [DSHEvent] = []

    var values: [DSHEvent] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    var containsFinal: Bool {
        values.contains { event in
            if case .final = event { return true }
            return false
        }
    }

    func append(_ event: DSHEvent) {
        lock.lock(); defer { lock.unlock() }
        stored.append(event)
    }
}
