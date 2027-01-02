import Foundation
import NotchUsageCore

@MainActor
enum AntigravityChatTests {
    static func run() {
        TestCase.run("N-024 从旧设置升级时默认关闭，切换显示保留现有 AI 顺序") {
            var original = PopupWorkspacePreferences(museComposerEnabled: true)
            original.moveConversation(.muse, relativeTo: .codex, after: false)
            let oldOrder = original.conversationOrder.filter { $0.rawValue != "antigravity" }
            let data = try JSONEncoder().encode(original)
            var legacy = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            legacy["antigravityComposerEnabled"] = nil
            legacy["conversationOrder"] = oldOrder.map(\.rawValue)
            var restored = try JSONDecoder().decode(PopupWorkspacePreferences.self,
                                                     from: JSONSerialization.data(withJSONObject: legacy))
            TestCase.expectEqual(restored.antigravityComposerEnabled, false)
            TestCase.expectEqual(restored.conversationOrder, oldOrder + [.antigravity])
            restored.setAntigravityComposerEnabled(true)
            TestCase.expectEqual(restored.visibleConversationSources, [.muse, .codex, .antigravity])
            let saved = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: JSONEncoder().encode(restored))
            TestCase.expectEqual(saved, restored)
            restored.setAntigravityComposerEnabled(false)
            TestCase.expectEqual(restored.conversationOrder.filter { $0 != .antigravity }, oldOrder)
            TestCase.expectEqual(restored.visibleConversationSources, [.muse, .codex, .workBuddy])
        }
        TestCase.run("N-024 设置搜索可进入 Antigravity，且连接检测与显示开关分离") {
            TestCase.expectEqual(PopupWorkspaceSettingsSection.sections(in: .aiPlatforms, matching: "antigravity"),
                                 [.antigravity])
            TestCase.expectEqual(WorkspaceTranscriptSource.antigravity.settingsSection, .antigravity)
            TestCase.expectEqual(AntigravityConnection.unchecked.summary.indicator, .idle)
            TestCase.expectEqual(AntigravityConnection.checking.summary.indicator, .checking)
            TestCase.expectEqual(AntigravityConnection.available("1.6.7").summary.indicator, .available)
            TestCase.expectEqual(AntigravityConnection.connected.summary.indicator, .connected)
            TestCase.expectEqual(AntigravityConnection.unavailable("需要权限").summary.indicator, .warning)
        }
        TestCase.run("N-024 相同提示词出现在其他会话时不能确认发送或者读取回复") {
            let anchor = AntigravityChatAnchor(sessionID: "original", prompts: ["第一轮"])
            let pending = anchor.preparing("下一轮")
            let other = snapshot("different", ["第一轮", "下一轮"])
            TestCase.expectEqual(anchor.matches(other), false)
            TestCase.expectEqual(pending.delivery(in: other), .conflict)
            TestCase.expectEqual(pending.delivery(in: snapshot("original", ["第一轮", "其他消息"])), .conflict)
            TestCase.expectEqual(pending.delivery(in: snapshot("original", ["第一轮", "下一轮", "其他消息"])), .conflict)
            TestCase.expectEqual(pending.delivery(in: snapshot("original", ["第一轮", "下一轮"])), .confirmed)
        }
        TestCase.run("N-024 发送结果不明时保持待核对，只有原会话的下一条消息能解除") {
            let anchor = AntigravityChatAnchor(sessionID: "original", prompts: ["重复消息"])
            let pending = anchor.preparing("重复消息")
            TestCase.expectEqual(pending.delivery(in: snapshot("original", ["重复消息"])), .pending)
            TestCase.expectEqual(pending.delivery(in: snapshot("different", ["重复消息", "重复消息"])), .conflict)
            TestCase.expectEqual(pending.delivery(in: snapshot("original", ["重复消息", "重复消息"])), .confirmed)
        }
        TestCase.run("N-024 新会话必须有独立标识并且从空记录开始") {
            TestCase.expectEqual(snapshot("original", []).isNewSession(after: "original"), false)
            TestCase.expectEqual(snapshot("other", ["已有消息"]).isNewSession(after: "original"), false)
            TestCase.expectEqual(snapshot("other", [], isGenerating: true).isNewSession(after: "original"), false)
            TestCase.expectEqual(snapshot("other", []).isNewSession(after: "original"), true)
        }
        TestCase.run("N-024 agy 缺失时不回退到当前目录或其他 CLI") {
            TestCase.expectNil(AntigravityCLIRunner.executable(in: ["PATH": ".:relative:/fixture/bin"]) {
                $0 != "/fixture/bin/agy"
            })
            TestCase.expectEqual(AntigravityCLIRunner.executable(in: ["PATH": "/fixture/bin"]) {
                $0 == "/fixture/bin/agy"
            }, "/fixture/bin/agy")
        }
        TestCase.run("N-024 agy 追问指定原会话，新对话不使用最近会话") {
            let fresh = AntigravityCLIRunner.arguments(prompt: "--continue", sessionID: nil)
            TestCase.expectEqual(fresh.contains("--continue"), false)
            TestCase.expectEqual(fresh.contains("--conversation"), false)
            TestCase.expectEqual(fresh, ["--mode", "plan", "--disable-slash-commands", "--output-format",
                                        "stream-json", "--print", "\n--continue"])
            let resume = AntigravityCLIRunner.arguments(prompt: "继续", sessionID: "session-1")
            TestCase.expectEqual(Array(resume.suffix(4)), ["--conversation", "session-1", "--print", "继续"])
        }
        TestCase.run("N-024 agy 输出跨会话时拒绝归入当前对话") {
            var output = AntigravityCLIStream(expectedID: "original")
            _ = try output.consume(Data(#"{"type":"system","subtype":"init","session_id":"original"}"#.utf8))
            var failure: AntigravityCLIError?
            do {
                _ = try output.consume(Data(#"{"type":"result","is_error":false,"session_id":"other","result":"reply"}"#.utf8))
            } catch {
                failure = error as? AntigravityCLIError
            }
            TestCase.expectEqual(failure, .sessionMismatch)
            TestCase.expectEqual(output.sessionID, "original")
            TestCase.expectEqual(output.reply, "")
            TestCase.expectEqual(output.diagnostic(exitStatus: 1, requestedStop: false).contains("标识冲突"), true)
        }
        TestCase.run("N-024 agy 仅退出或缺少可信会话标识时不确认成功") {
            var incomplete = AntigravityCLIStream(expectedID: "original")
            _ = try incomplete.consume(Data(#"{"type":"result","is_error":false,"result":"reply"}"#.utf8))
            TestCase.expectEqual(incomplete.outcome(exitStatus: 0, requestedStop: false), .unconfirmed)
            var unknown = AntigravityCLIStream(expectedID: nil)
            _ = try unknown.consume(Data(#"{"type":"unrecognized","session_id":"other","text":"unverified"}"#.utf8))
            TestCase.expectNil(unknown.sessionID)
            TestCase.expectEqual(unknown.reply, "")
            var malformed: AntigravityCLIError?
            do { _ = try unknown.consume(Data("not JSON".utf8)) }
            catch { malformed = error as? AntigravityCLIError }
            TestCase.expectEqual(malformed, .invalidOutput)
        }
        TestCase.run("N-024 agy 本地停止保留部分回复并区分源端确认") {
            var output = AntigravityCLIStream(expectedID: nil)
            _ = try output.consume(Data(#"{"type":"init","session_id":"original"}"#.utf8))
            _ = try output.consume(Data(#"{"type":"message","role":"assistant","content":"partial","delta":true}"#.utf8))
            TestCase.expectEqual(output.reply, "partial")
            TestCase.expectEqual(output.outcome(exitStatus: 130, requestedStop: true), .locallyStopped)
            _ = try output.consume(Data(#"{"type":"result","status":"cancelled","session_id":"original"}"#.utf8))
            TestCase.expectEqual(output.outcome(exitStatus: 130, requestedStop: true), .sourceStopped)
            TestCase.expectEqual(output.reply, "partial")
        }
        TestCase.run("N-024 agy 完成事件与正常退出共同确认本轮回复") {
            var output = AntigravityCLIStream(expectedID: "original")
            _ = try output.consume(Data(#"{"type":"init","conversation_id":"original"}"#.utf8))
            _ = try output.consume(Data(#"{"type":"message","role":"assistant","content":"partial","delta":true}"#.utf8))
            _ = try output.consume(Data(#"{"type":"result","status":"success","result":"final"}"#.utf8))
            TestCase.expectEqual(output.reply, "final")
            TestCase.expectEqual(output.outcome(exitStatus: 1, requestedStop: false), .unconfirmed)
            TestCase.expectEqual(output.outcome(exitStatus: 0, requestedStop: false), .completed)
        }
        TestCase.run("N-024 agy 新对话返回旧会话标识时拒绝接收回复") {
            var output = AntigravityCLIStream(expectedID: nil, previousIDs: ["original"])
            var failure: AntigravityCLIError?
            do {
                _ = try output.consume(Data(#"{"type":"init","session_id":"original"}"#.utf8))
            } catch {
                failure = error as? AntigravityCLIError
            }
            TestCase.expectEqual(failure, .sessionMismatch)
            TestCase.expectNil(output.sessionID)
        }
        TestCase.run("N-024 agy 分段输出和截断尾帧保留已收到的回复") {
            var output = AntigravityCLIStream(expectedID: "original")
            let first = #"{"type":"init","session_id":"original"}"#
            let fragment = #"{"type":"message","role":"assistant","content":"回复片段","delta":true}"#
            let bytes = Data((first + "\n" + fragment + "\n").utf8)
            let split = (first + "\n" + #"{"type":"message","role":"assistant","content":""#).utf8.count + 1
            var visibleReply = ""
            try output.receive(Data(bytes.prefix(split))) { _, reply in visibleReply = reply }
            TestCase.expectEqual(visibleReply, "")
            try output.receive(Data(bytes.dropFirst(split))) { _, reply in visibleReply = reply }
            TestCase.expectEqual(visibleReply, "回复片段")
            try output.receive(Data(#"{"type":"result","status":"suc"#.utf8)) { _, reply in visibleReply = reply }

            var failure: AntigravityCLIError?
            do {
                try output.finishOutput(requestedStop: false) { _, reply in visibleReply = reply }
            } catch {
                failure = error as? AntigravityCLIError
            }
            TestCase.expectEqual(failure, .invalidOutput)
            TestCase.expectEqual(output.outcome(exitStatus: 0, requestedStop: false), .unconfirmed)
            TestCase.expectEqual(visibleReply, "回复片段")
        }
        TestCase.run("N-024 agy 本地停止时截断尾帧不冒充源端确认") {
            var output = AntigravityCLIStream(expectedID: "original")
            try output.receive(Data((#"{"type":"init","session_id":"original"}"# + "\n").utf8)) { _, _ in }
            try output.receive(Data(#"{"type":"result","status":"cancelled""#.utf8)) { _, _ in }
            try output.finishOutput(requestedStop: true) { _, _ in }
            TestCase.expectEqual(output.outcome(exitStatus: 130, requestedStop: true), .locallyStopped)
        }
        TestCase.run("N-024 agy 无末尾换行的完整结果仍按会话和退出码确认") {
            var output = AntigravityCLIStream(expectedID: "original")
            var visibleReply = ""
            let result = #"{"type":"result","status":"success","session_id":"original","result":"完成"}"#
            try output.receive(Data(result.utf8)) { _, reply in visibleReply = reply }
            TestCase.expectEqual(visibleReply, "")
            try output.finishOutput(requestedStop: false) { _, reply in visibleReply = reply }
            TestCase.expectEqual(visibleReply, "完成")
            TestCase.expectEqual(output.outcome(exitStatus: 0, requestedStop: false), .completed)
        }
        TestCase.run("N-024 agy 协议诊断保留字段和退出码并省略会话内容") {
            var output = AntigravityCLIStream(expectedID: nil)
            _ = try output.consume(Data(#"{"type":"init","session_id":"fixture-session"}"#.utf8))
            _ = try output.consume(Data(#"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"fixture-private-reply"}]}}"#.utf8))
            _ = try output.consume(Data(#"{"type":"result","status":"success","result":"fixture-private-reply"}"#.utf8))
            let diagnostic = output.diagnostic(exitStatus: 0, requestedStop: false)
            TestCase.expectEqual(diagnostic.contains("session_id"), true)
            TestCase.expectEqual(diagnostic.contains("message.content"), true)
            TestCase.expectEqual(diagnostic.contains("退出码 0"), true)
            TestCase.expectEqual(diagnostic.contains("fixture-private-reply"), false)
            TestCase.expectEqual(diagnostic.contains("fixture-session"), false)
        }
        TestCase.run("N-024 桌面续接拒绝互相冲突的会话标识") {
            let first = "1F42F83E-A701-4D5F-9AB1-E7503CBD3E29"
            let other = "7D9225C2-1C7B-4ED9-B5E8-D53E7CFA022A"
            TestCase.expectEqual(
                AntigravityChatAnchor.desktopSessionID(transcriptIdentifier: first, panelIdentifier: "session-" + first),
                first.lowercased()
            )
            TestCase.expectNil(
                AntigravityChatAnchor.desktopSessionID(transcriptIdentifier: first, panelIdentifier: "session-" + other)
            )
            TestCase.expectNil(AntigravityChatAnchor.desktopSessionID(transcriptIdentifier: "测试", panelIdentifier: other))
        }
        TestCase.run("N-024 输入已有会话 ID 后只续接明确指定的会话") {
            let id = "1F42F83E-A701-4D5F-9AB1-E7503CBD3E29"
            let pasted = AntigravityCLIStream.pastedSessionIdentifier(" \(id)\n")
            TestCase.expectEqual(pasted, id.lowercased())
            TestCase.expectNil(AntigravityCLIStream.pastedSessionIdentifier("agy --conversation \(id)"))
            TestCase.expectNil(AntigravityCLIStream.pastedSessionIdentifier("\(id)\n--continue"))
            TestCase.expectNil(AntigravityCLIStream.pastedSessionIdentifier(" \n"))

            let arguments = AntigravityCLIRunner.arguments(prompt: "继续", sessionID: pasted)
            TestCase.expectEqual(Array(arguments.suffix(4)), ["--conversation", id.lowercased(), "--print", "继续"])
            TestCase.expectEqual(AntigravityCLIRunner.arguments(prompt: "新对话", sessionID: nil).contains("--conversation"),
                                 false)
        }
        TestCase.run("N-024 已有会话的桌面校验允许此前历史并核对 ID 与末尾消息") {
            let current = AntigravityChatAnchor(sessionID: "original", prompts: ["来自 Nexus"])
            let withEarlierTurns = snapshot("original", ["此前消息", "来自 Nexus"])
            TestCase.expectEqual(current.matches(withEarlierTurns), false)
            TestCase.expectEqual(current.matches(withEarlierTurns, allowingEarlierTurns: true), true)
            TestCase.expectEqual(current.matches(snapshot("other", ["此前消息", "来自 Nexus"]), allowingEarlierTurns: true),
                                 false)
            TestCase.expectEqual(current.matches(snapshot("original", ["来自 Nexus", "后来消息"]), allowingEarlierTurns: true),
                                 false)
            TestCase.expectEqual(current.matches(snapshot("original", []), allowingEarlierTurns: true), false)
        }
    }

    private static func snapshot(_ id: String, _ prompts: [String],
                                 isGenerating: Bool = false) -> AntigravityChatSnapshot {
        .init(sessionID: id, turns: prompts.map { .init(prompt: $0, reply: "") }, isGenerating: isGenerating)
    }
}
