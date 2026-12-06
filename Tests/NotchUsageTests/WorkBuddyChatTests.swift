import Foundation
import NotchUsageCore

@MainActor
enum WorkBuddyChatTests {
    static func run() async {
        TestCase.run("WorkBuddy can open the shared transcript when the Codex composer is hidden") {
            var prefs = PopupWorkspacePreferences.default
            prefs.codexUsageEnabled = false
            prefs.workBuddyStatusEnabled = true
            TestCase.expectEqual(WorkspaceTranscriptSource.workBuddy.isEnabled(in: prefs), true)
            TestCase.expectEqual(WorkspaceTranscriptSource.codex.isEnabled(in: prefs), false)

            prefs.codexUsageEnabled = true
            prefs.codexComposerEnabled = false
            TestCase.expectEqual(WorkspaceTranscriptSource.workBuddy.isEnabled(in: prefs), true)
            TestCase.expectEqual(WorkspaceTranscriptSource.codex.isEnabled(in: prefs), false)

            prefs.codexComposerEnabled = true
            prefs.workBuddyStatusEnabled = false
            TestCase.expectEqual(WorkspaceTranscriptSource.workBuddy.isEnabled(in: prefs), false)
            TestCase.expectEqual(WorkspaceTranscriptSource.codex.isEnabled(in: prefs), true)
        }

        await TestCase.run("WorkBuddy streams a delta and resumes the exact CLI session") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let session = UUID()
            let executable = directory.appendingPathComponent("codebuddy")
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: directory) }
                let fixture = """
                #!/bin/sh
                case "$1" in
                  --session-id) printf '%s' "$2" > fixture-session; reply=first ;;
                  --resume) [ "$2" = "$(cat fixture-session)" ] || exit 3; reply=second ;;
                  *) exit 2 ;;
                esac
                printf '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"prefix"}}}\\n'
                printf '{"type":"result","subtype":"success","is_error":false,"result":"%s","session_id":"%s"}\\n' "$reply" "$2"
                """
                try fixture.write(to: executable, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
                let runner = WorkBuddyChatRunner(executablePath: executable.path)
                for (resuming, reply) in [(false, "first"), (true, "second")] {
                    var events: [WorkBuddyChatEvent] = []
                    for try await event in runner.chat(
                        prompt: "check", directory: directory, sessionID: session, resuming: resuming,
                        control: WorkBuddyChatControl()
                    ) {
                        events.append(event)
                    }
                    TestCase.expectEqual(events, [.delta("prefix"), .completed(reply)])
                }
            } catch {
                TestCase.expectEqual(String(describing: error), "no error")
            }
        }
    }
}
