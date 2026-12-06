import Foundation
import NotchUsageCore

@MainActor
enum MuseReconnectTests {
    static func run() async {
        await TestCase.run("Muse 重连卡住后重启 CLI，保留草稿与待确认消息", testStalledReconnectRestartsBridgeAndPreservesBothMessages)
        await TestCase.run("Muse CLI 在等待期内自行恢复，保留原进程", testNativeReconnectWithinGraceKeepsOriginalBridge)
        await TestCase.run("Muse CLI 意外退出后重新打开主聊天", testUnexpectedExitReopensMainChat)
        await TestCase.run("Muse 等待延时重连时可以立即手动重试", testRepeatedFailuresStopAutomaticRecoveryAndAllowManualRetry)
        await TestCase.run("Muse 临时连接失败后延时重试，恢复时保留草稿", testBackgroundRecoveryAfterTemporaryFailures)
        await TestCase.run("Muse 授权失效时停止自动重试", testAuthorizationFailureEndsAutomaticRecovery)
        await TestCase.run("Muse 手动断开后取消重连", testManualDisconnectCancelsRecovery)
        await TestCase.run("Muse 连接监测持久记录断线、失败和恢复且不写原始错误", testConnectionMonitoring)
    }
    private static func testStalledReconnectRestartsBridgeAndPreservesBothMessages() async throws {
        let bridge = BridgeFactory()
        let model = bridge.makeModel()
        defer { model.disconnect() }
        let original = try await connect(model, using: bridge)
        model.draft = "待确认的消息"
        model.send()
        model.draft = "另一个草稿"

        try original.emitConnection("offline")
        try await waitUntil { model.state == .reconnecting }
        TestCase.expectEqual(model.canSend, false)
        try await waitUntil { bridge.processes.count == 2 }
        TestCase.expectEqual(original.stopped, true)
        let replacement = bridge.processes[1]
        try replacement.openMainChat()
        try await waitUntil { model.state == .connected }

        TestCase.expectEqual(replacement.methods, ["open"])
        TestCase.expectEqual(model.draft, "另一个草稿")
        TestCase.expectEqual(model.unsentMessage, "待确认的消息")
        TestCase.expectEqual(model.canSend, true)
        model.send()
        try replacement.emit(#"{"id":3,"result":{"sent":true}}"#)
        try await waitUntil { !model.sending }
        model.recoverUnconfirmedMessage()
        TestCase.expectEqual(model.draft, "待确认的消息")
        TestCase.expectEqual(replacement.methods, ["open", "send"])
    }

    private static func testNativeReconnectWithinGraceKeepsOriginalBridge() async throws {
        let bridge = BridgeFactory()
        let model = bridge.makeModel()
        defer { model.disconnect() }
        let original = try await connect(model, using: bridge)
        try original.emitConnection("offline")
        try await waitUntil { model.state == .reconnecting }
        try original.emitConnection("online")
        try await waitUntil { model.state == .connected }

        try await Task.sleep(for: .milliseconds(250))
        TestCase.expectEqual(bridge.processes.count, 1)
        TestCase.expectEqual(original.stopped, false)
    }

    private static func testUnexpectedExitReopensMainChat() async throws {
        let bridge = BridgeFactory()
        let model = bridge.makeModel()
        defer { model.disconnect() }
        let original = try await connect(model, using: bridge)
        original.exit()
        try await waitUntil { model.state == .reconnecting && bridge.processes.count == 2 }

        let replacement = bridge.processes[1]
        try replacement.openMainChat()
        try await waitUntil { model.state == .connected }
        TestCase.expectEqual(replacement.methods, ["open"])
    }

    private static func testRepeatedFailuresStopAutomaticRecoveryAndAllowManualRetry() async throws {
        let bridge = BridgeFactory()
        let model = bridge.makeModel()
        defer { model.disconnect() }
        let original = try await connect(model, using: bridge)

        try original.emitConnection("offline")
        try await waitUntil { bridge.processes.count == 2 }
        try bridge.processes[1].emit(#"{"id":1,"error":{"kind":"connection"}}"#)
        try await waitUntil { bridge.processes.count == 3 }
        // The second recovery bridge never answers. Its handshake must time out.
        try await waitUntil { model.state == .waitingToRetry }
        TestCase.expectEqual(model.canConnect, true)
        TestCase.expectEqual(bridge.processes[2].stopped, true)
        try await Task.sleep(for: .milliseconds(75))
        TestCase.expectEqual(bridge.processes.count, 3)

        _ = try await connect(model, using: bridge)
        TestCase.expectEqual(bridge.processes.count, 4)
    }

    private static func testBackgroundRecoveryAfterTemporaryFailures() async throws {
        let bridge = BridgeFactory()
        let model = bridge.makeModel(backgroundRetryDelays: [.milliseconds(40), .milliseconds(60)])
        defer { model.disconnect() }
        let original = try await connect(model, using: bridge)
        model.draft = "保留的草稿"
        try original.emitConnection("offline")
        try await waitUntil { bridge.processes.count == 2 }

        let timeout = #"{"id":1,"error":{"kind":"timeout"}}"#
        try bridge.processes[1].emit(timeout)
        try await waitUntil { bridge.processes.count == 3 }
        try bridge.processes[2].emit(timeout)
        try await waitUntil { model.state == .waitingToRetry }
        TestCase.expectEqual(model.canConnect, true)

        try await waitUntil { bridge.processes.count == 4 }
        try bridge.processes[3].emit(#"{"event":"connection","data":{"state":"auth_needed","detail":"api/session -> 503"}}"#)
        try await waitUntil { model.state == .waitingToRetry }
        try await waitUntil { bridge.processes.count == 5 }
        try bridge.processes[4].openMainChat()
        try await waitUntil { model.state == .connected }
        TestCase.expectEqual(model.draft, "保留的草稿")
        try await Task.sleep(for: .milliseconds(100))
        TestCase.expectEqual(bridge.processes.count, 5)
    }

    private static func testAuthorizationFailureEndsAutomaticRecovery() async throws {
        let bridge = BridgeFactory()
        let model = bridge.makeModel(backgroundRetryDelays: [.milliseconds(25)])
        defer { model.disconnect() }
        let original = try await connect(model, using: bridge)
        try original.emitConnection("offline")
        try await waitUntil { bridge.processes.count == 2 }
        try bridge.processes[1].emit(#"{"event":"connection","data":{"state":"auth_needed","detail":"api/session -> 401"}}"#)

        try await waitUntil { model.state == .authorizationRequired }
        try await Task.sleep(for: .milliseconds(75))
        TestCase.expectEqual(bridge.processes.count, 2)
    }

    private static func testManualDisconnectCancelsRecovery() async throws {
        let bridge = BridgeFactory()
        let model = bridge.makeModel()
        let original = try await connect(model, using: bridge)
        try original.emitConnection("offline")
        try await waitUntil { model.state == .reconnecting }
        model.disconnect()

        try await Task.sleep(for: .milliseconds(250))
        TestCase.expectEqual(model.state, .disconnected)
        TestCase.expectEqual(bridge.processes.count, 1)
        TestCase.expectEqual(original.stopped, true)
    }

    private static func testConnectionMonitoring() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let logURL = directory.appendingPathComponent("MuseConnection.log")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try String(repeating: "较早的连接记录\n", count: 300).write(to: logURL, atomically: true, encoding: .utf8)
        let bridge = BridgeFactory()
        let model = bridge.makeModel(connectionLogURL: logURL)
        let original = try await connect(model, using: bridge)

        try original.emit(#"{"event":"connection","data":{"state":"offline","detail":"SSL certificate verify failed; secret=private-test-value"}}"#)
        try await waitUntil { bridge.processes.count == 2 }
        try bridge.processes[1].emit(#"{"id":1,"error":{"kind":"gateway","status":503,"message":"private-test-value"}}"#)
        try await waitUntil { bridge.processes.count == 3 && model.state == .reconnecting }
        try bridge.processes[2].emit(#"{"event":"ready","data":{"version":"0.3.16","demo":false}}"#)
        try await waitUntil { bridge.processes[2].methods == ["open"] }
        try await waitUntil { model.state == .waitingToRetry }

        model.connect()
        try await waitUntil { bridge.processes.count == 4 }
        try bridge.processes[3].emit(#"{"event":"connection","data":{"state":"auth_needed","detail":"api/session -> 401 (cookies expired?) private-test-value"}}"#)
        try await waitUntil { model.state == .authorizationRequired }
        _ = try await connect(model, using: bridge)
        model.shutdown()

        let nextBridge = BridgeFactory()
        let nextModel = nextBridge.makeModel(connectionLogURL: logURL)
        _ = try await connect(nextModel, using: nextBridge)
        let log = try String(contentsOf: logURL, encoding: .utf8)
        for fragment in ["TLS", "自动重连第 1 次", "HTTP 503", "自动重连第 2 次",
                         "打开主聊天 · 请求超时", "等待延时自动重连", "网页登录授权",
                         "HTTP 401", "手动连接已恢复", "中断约", "Nexus 退出"] {
            TestCase.expectEqual(log.contains(fragment), true)
        }
        TestCase.expectEqual(log.contains("private-test-value"), false)
        TestCase.expectEqual(log.components(separatedBy: "主聊天已连接").count - 1, 3)
        TestCase.expectEqual(log.split(separator: "\n").count, 300)
        nextModel.disconnect()
    }

    private static func connect(_ model: MuseChatModel, using bridge: BridgeFactory) async throws -> FakeBridge {
        let currentCount = bridge.processes.count
        model.connect()
        try await waitUntil { bridge.processes.count > currentCount }
        let process = bridge.processes[currentCount]
        try process.openMainChat()
        try await waitUntil { model.state == .connected }
        return process
    }

    private static func waitUntil(_ predicate: () -> Bool) async throws {
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: .seconds(2))
        while !predicate() {
            guard clock.now < end else { throw TestError.conditionTimedOut }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private enum TestError: Error { case conditionTimedOut }
}

@MainActor
private final class BridgeFactory {
    private(set) var processes: [FakeBridge] = []

    func makeModel(connectionLogURL: URL? = nil, backgroundRetryDelays: [Duration] = [.seconds(5)]) -> MuseChatModel {
        MuseChatModel(makeProcess: {
            let process = FakeBridge()
            self.processes.append(process)
            return process
        }, requestTimeout: .milliseconds(300), reconnectGrace: .milliseconds(150), retryDelay: .milliseconds(25),
           connectionLogURL: connectionLogURL, backgroundRetryDelays: backgroundRetryDelays)
    }
}

@MainActor
private final class FakeBridge: MuseCLIConnection {
    let records: AsyncStream<MuseCLIRecord>
    private let continuation: AsyncStream<MuseCLIRecord>.Continuation
    private(set) var methods: [String] = []
    private(set) var stopped = false

    init() {
        (records, continuation) = AsyncStream.makeStream()
    }

    func write(_ request: MuseCLIRequest) throws {
        guard let payload = try JSONSerialization.jsonObject(with: request.line()) as? [String: Any],
              let method = payload["method"] as? String else {
            throw EncodingError.invalidValue(request, .init(codingPath: [], debugDescription: "Missing bridge method"))
        }
        methods.append(method)
    }

    func stop() {
        stopped = true
        exit()
    }

    func exit() {
        continuation.finish()
    }

    func openMainChat() throws {
        try emit(#"{"event":"ready","data":{"version":"0.3.16","demo":false}}"#)
        try emit(#"{"event":"connection","data":{"state":"online","detail":null}}"#)
        try emit(#"{"id":1,"result":{"chat":{"session_id":null},"messages":[]}}"#)
    }

    func emitConnection(_ state: String) throws {
        try emit(#"{"event":"connection","data":{"state":"\#(state)","detail":null}}"#)
    }

    func emit(_ json: String) throws {
        continuation.yield(try JSONDecoder().decode(MuseCLIRecord.self, from: Data(json.utf8)))
    }
}
