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

        await TestCase.run("WorkBuddy 从 ACP 读取模型选项，重名选项保留各自 ID") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let script = directory.appendingPathComponent("codebuddy")
            try """
            #!/usr/bin/python3
            import json, sys
            def read(): return json.loads(sys.stdin.readline())
            def respond(id,result): print(json.dumps({'jsonrpc':'2.0','id':id,'result':result}), flush=True)
            assert '--acp' in sys.argv and '--print' not in sys.argv
            request = read()
            assert request['jsonrpc'] == '2.0' and request['method'] == 'initialize'
            respond(request['id'], {'protocolVersion':1})
            request = read()
            assert request['method'] == 'session/new' and request['params']['mcpServers'] == []
            respond(request['id'], {'configOptions':[
                {'id':'mode','options':[{'value':'default','name':'Default'}]},
                {'id':'model','options':[{'value':'fast-free','name':'Flash'},{'value':'fast','name':'Flash'},{'value':'fast','name':'Duplicate'}]}
            ]})
            """.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let options = try await WorkBuddyModelCatalog(executablePath: script.path).fetch()
            TestCase.expectEqual(options.map(\.id), ["fast-free", "fast"])
            TestCase.expectEqual(options.map(\.displayName), ["Flash", "Flash"])
        }

        await TestCase.run("WorkBuddy streams a delta and resumes the exact CLI session with its selected model") {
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
                session_id="$2"
                shift 2
                selected_model=""
                while [ "$#" -gt 0 ]; do
                  case "$1" in
                    --model) selected_model="$2"; shift 2 ;;
                    --) break ;;
                    *) shift ;;
                  esac
                done
                [ "$selected_model" = "fixture-fast-model" ] || exit 4
                printf '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"prefix"}}}\\n'
                printf '{"type":"result","subtype":"success","is_error":false,"result":"%s","session_id":"%s"}\\n' "$reply" "$session_id"
                """
                try fixture.write(to: executable, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
                let runner = WorkBuddyChatRunner(executablePath: executable.path)
                for (resuming, reply) in [(false, "first"), (true, "second")] {
                    var events: [WorkBuddyChatEvent] = []
                    for try await event in runner.chat(
                        prompt: "check", directory: directory, sessionID: session, resuming: resuming,
                        model: "fixture-fast-model", control: WorkBuddyChatControl()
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
