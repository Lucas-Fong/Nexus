import Foundation
import NotchUsageCore

@MainActor
enum MuseChatTests {
    static func run() {
        TestCase.run("仅开启 Muse 时仍显示 AI 对话区") {
            var settings = PopupWorkspacePreferences(
                codexUsageEnabled: false, chatModelComposerEnabled: false,
                workBuddyStatusEnabled: false, tickTickTasksEnabled: false
            )
            TestCase.expectEqual(settings.workspaceCardSections, [.quickCapture])
            TestCase.expectEqual(WorkspaceTranscriptSource.muse.isEnabled(in: settings), false)
            settings.museComposerEnabled = true
            TestCase.expectEqual(settings.workspaceCardSections, [.aiChat, .quickCapture])
            TestCase.expectEqual(WorkspaceTranscriptSource.muse.isEnabled(in: settings), true)
            TestCase.expectEqual(WorkspaceTranscriptSource.codex.isEnabled(in: settings), false)
            let layout = NotchCardLayout.resolve(preferences: settings, taskCount: 0, hasTickTickMessage: false)
            TestCase.expectEqual(layout.showsCard, true)
            TestCase.expectEqual(layout.cardHeight, 188)
            let saved = try JSONEncoder().encode(settings)
            let restored = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: saved)
            TestCase.expectEqual(restored.museComposerEnabled, true)
        }
        TestCase.run("Muse CLI 首次明确选择主聊天，发送只传当前消息") {
            let open = try MuseCLIRequest(id: 1, action: .openMainChat).line()
            let send = try MuseCLIRequest(id: 2, action: .send("青竹\n你好")).line()
            let openJSON = try JSONSerialization.jsonObject(with: open) as? [String: Any]
            let sendJSON = try JSONSerialization.jsonObject(with: send) as? [String: Any]
            let openParams = openJSON?["params"] as? [String: Any]
            let sendParams = sendJSON?["params"] as? [String: Any]
            TestCase.expectEqual(openJSON?["method"] as? String, "open")
            TestCase.expectEqual(openParams?["session_id"] is NSNull, true)
            TestCase.expectEqual(sendJSON?["method"] as? String, "send")
            TestCase.expectEqual(sendParams?["text"] as? String, "青竹\n你好")
            TestCase.expectEqual(sendParams?.count, 1)
        }
        TestCase.run("Muse CLI 流式快照更新原消息，主聊天限制与授权失败可识别") {
            func parse(_ line: String) throws -> MuseCLIRecord {
                try JSONDecoder().decode(MuseCLIRecord.self, from: Data(line.utf8))
            }
            var transcript = MuseCLITranscript()
            let history = try parse(#"{"id":1,"result":{"chat":{"session_id":null},"messages":[{"seq":3,"id":"u1","role":"user","text":"第一问","final":true}]}}"#)
            TestCase.expectEqual(history.result?.chat?.isMainChat, true)
            transcript.merge(history.result?.messages ?? [])
            let draft = try parse(#"{"event":"draft","data":{"session_id":null,"message":{"seq":4,"id":"a1","role":"assistant","text":"第一","final":false}}}"#)
            let report = try parse(#"{"event":"message","data":{"session_id":null,"message":{"seq":4,"id":"a1","role":"assistant","text":"第一答","final":true}}}"#)
            for record in [draft, report, draft] {
                if let message = record.data?.message { transcript.merge([message]) }
            }
            TestCase.expectEqual(transcript.messages.map(\.text), ["第一问", "第一答"])
            TestCase.expectEqual(transcript.messages.last?.isFinal, true)
            TestCase.expectEqual(try parse(#"{"id":1,"error":{"kind":"auth"}}"#).error?.kind, "auth")
            let side = try parse(#"{"event":"message","data":{"session_id":"another-chat"}}"#)
            TestCase.expectEqual(side.data?.isMainChat, false)
        }
    }
}
