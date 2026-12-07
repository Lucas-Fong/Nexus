import Foundation
import NotchUsageCore

@MainActor
enum CodexTaskDispatcherTests {
    static func run() async {
        TestCase.run("Codex task locator prefers the desktop app CLI and respects an explicit override") {
            let desktop = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
            TestCase.expectEqual(CodexTaskExecutableLocator.preferredPath(environment: [:], desktopPath: desktop, fallbackPath: "/old/codex", isExecutable: { _ in true }), desktop)
            TestCase.expectEqual(CodexTaskExecutableLocator.preferredPath(environment: ["CODEX_BIN": "/custom/codex"], desktopPath: desktop, fallbackPath: "/old/codex", isExecutable: { _ in true }), "/custom/codex")
        }
        await TestCase.run("Codex dispatch retains the process after accepting the turn") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let script = directory.appendingPathComponent("codex")
            let marker = directory.appendingPathComponent("completed")
            let source = """
            #!/usr/bin/python3
            import json, sys, time
            def read(): return json.loads(sys.stdin.readline())
            def emit(x): print(json.dumps(x), flush=True)
            assert read()['method'] == 'initialize'
            emit({'id':1,'result':{}})
            assert read()['method'] == 'initialized'
            request = read()
            assert request['method'] == 'thread/start'
            assert request['params']['cwd'] == \(String(reflecting: directory.path))
            assert 'model' not in request['params']
            emit({'id':2,'result':{'thread':{'id':'test-thread'}}})
            request = read()
            assert request['method'] == 'turn/start'
            assert request['params']['input'][0]['text'] == '测试内容'
            emit({'id':3,'result':{'turn':{'id':'test-turn'}}})
            time.sleep(0.4)
            open(\(String(reflecting: marker.path)), 'w').write('done')
            emit({'method':'turn/completed','params':{'turn':{'status':'completed'}}})
            """
            try source.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let dispatcher = CodexTaskDispatcher(executablePath: script.path)
            let receipt = try await dispatcher.send(prompt: "测试内容", workingDirectory: directory)
            TestCase.expectEqual(receipt.threadID, "test-thread")
            try await Task.sleep(nanoseconds: 800_000_000)
            TestCase.expectEqual(FileManager.default.fileExists(atPath: marker.path), true)
        }
        await TestCase.run("Codex chat streams deltas and resumes the same thread") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let script = directory.appendingPathComponent("codex")
            try """
            #!/usr/bin/python3
            import json, sys
            def read(): return json.loads(sys.stdin.readline())
            def emit(x): print(json.dumps(x), flush=True)
            read(); emit({'id':1,'result':{}})
            read()
            request = read()
            if request['method'] == 'thread/resume':
                assert request['params']['threadId'] == 'test-thread'
                answer = ['sec', 'ond']
            else:
                assert request['method'] == 'thread/start'
                answer = ['fir', 'st']
            assert request['params']['model'] == 'fixture-fast-model'
            emit({'id':2,'result':{'thread':{'id':'test-thread'}}})
            request = read()
            assert request['params']['threadId'] == 'test-thread'
            emit({'id':3,'result':{'turn':{'id':'test-turn'}}})
            emit({'method':'item/started','params':{'threadId':'test-thread','turnId':'test-turn','item':{'type':'commandExecution','id':'test-tool'}}})
            emit({'method':'item/completed','params':{'threadId':'test-thread','turnId':'test-turn','item':{'type':'commandExecution','id':'test-tool'}}})
            for delta in answer:
                emit({'method':'item/agentMessage/delta','params':{'threadId':'test-thread','turnId':'test-turn','delta':delta}})
            emit({'method':'turn/completed','params':{'threadId':'test-thread','turn':{'id':'test-turn','status':'completed'}}})
            """.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let dispatcher = CodexTaskDispatcher(executablePath: script.path)
            var threadID: String?
            for expected in [["fir", "st"], ["sec", "ond"]] {
                var deltas: [String] = []
                var toolActivity: [Bool] = []
                for try await event in dispatcher.chat(prompt: "测试", workingDirectory: directory,
                                                       threadID: threadID, model: "fixture-fast-model") {
                    switch event {
                    case .accepted(let id): threadID = id
                    case .delta(let text): deltas.append(text)
                    case .working(let active): toolActivity.append(active)
                    case .needsAttention: TestCase.expectEqual(true, false)
                    }
                }
                TestCase.expectEqual(threadID, "test-thread")
                TestCase.expectEqual(deltas, expected)
                TestCase.expectEqual(toolActivity, [true, false])
            }
        }
        await TestCase.run("Codex chat gives the local agent document paths and sends images as image input") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let document = directory.appendingPathComponent("复盘 A #1.pptx")
            let image = directory.appendingPathComponent("截图.png")
            try Data([0]).write(to: document)
            try Data([0]).write(to: image)
            let script = directory.appendingPathComponent("codex")
            try """
            #!/usr/bin/python3
            import json, sys
            def read(): return json.loads(sys.stdin.readline())
            def emit(x): print(json.dumps(x), flush=True)
            read(); emit({'id':1,'result':{}})
            read(); read(); emit({'id':2,'result':{'thread':{'id':'attachment-thread'}}})
            inputs = read()['params']['input']
            assert len(inputs) == 2
            assert inputs[0]['type'] == 'text'
            message = inputs[0]['text']
            assert message.startswith('请读附件\\n')
            assert json.loads(message.splitlines()[-1]) == [\(String(reflecting: document.path))]
            assert inputs[1] == {'type':'localImage','path':\(String(reflecting: image.path))}
            emit({'id':3,'result':{'turn':{'id':'attachment-turn'}}})
            emit({'method':'turn/completed','params':{'turn':{'status':'completed'}}})
            """.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let dispatcher = CodexTaskDispatcher(executablePath: script.path)
            var threadID: String?
            for try await event in dispatcher.chat(prompt: "请读附件", attachments: [document, image, document],
                                                   workingDirectory: directory, threadID: nil) {
                if case .accepted(let id) = event { threadID = id }
            }
            TestCase.expectEqual(threadID, "attachment-thread")
        }
        await TestCase.run("Codex chat identifies an unavailable attachment before starting the CLI") {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
            let dispatcher = CodexTaskDispatcher(executablePath: "/nonexistent")
            do {
                for try await _ in dispatcher.chat(prompt: "请读附件", attachments: [file],
                                                   workingDirectory: FileManager.default.temporaryDirectory, threadID: nil) {}
                TestCase.expectEqual(true, false)
            } catch {
                TestCase.expectEqual(error as? CodexTaskDispatchError, .unreadableAttachment(file.lastPathComponent))
            }
        }
        await TestCase.run("Codex chat reports interruption and inactivity timeout") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let script = directory.appendingPathComponent("codex")
            try """
            #!/usr/bin/python3
            import json, sys
            def read(): return json.loads(sys.stdin.readline())
            def emit(x): print(json.dumps(x), flush=True)
            read(); emit({'id':1,'result':{}})
            read(); read(); emit({'id':2,'result':{'thread':{'id':'test-thread'}}})
            prompt = read()['params']['input'][0]['text']
            emit({'id':3,'result':{'turn':{'id':'test-turn'}}})
            request = read()
            assert prompt == 'stop'
            assert request['method'] == 'turn/interrupt'
            assert request['params'] == {'threadId':'test-thread','turnId':'test-turn'}
            emit({'id':request['id'],'result':{}})
            emit({'method':'turn/completed','params':{'threadId':'test-thread','turn':{'id':'test-turn','status':'interrupted'}}})
            """.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let dispatcher = CodexTaskDispatcher(executablePath: script.path)
            for (prompt, expected) in [("stop", CodexChatError.interrupted), ("timeout", .timedOut)] {
                let control = CodexChatControl(inactivityLimit: 1)
                do {
                    for try await event in dispatcher.chat(prompt: prompt, workingDirectory: directory,
                                                            threadID: nil, control: control) {
                        if case .accepted = event, prompt == "stop" { control.stop() }
                    }
                    TestCase.expectEqual(true, false)
                } catch {
                    TestCase.expectEqual(error as? CodexChatError, expected)
                }
            }
        }
        await TestCase.run("Codex dispatch rejects empty prompts before starting a process") {
            let dispatcher = CodexTaskDispatcher(executablePath: "/nonexistent")
            do {
                _ = try await dispatcher.send(prompt: "  ", workingDirectory: FileManager.default.homeDirectoryForCurrentUser)
                TestCase.expectEqual(true, false)
            } catch {
                TestCase.expectEqual(error as? CodexTaskDispatchError, .emptyPrompt)
            }
        }
        await TestCase.run("Codex dispatch rejects approval requests instead of approving them") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let script = directory.appendingPathComponent("codex")
            let marker = directory.appendingPathComponent("denied")
            let source = """
            #!/usr/bin/python3
            import json, sys
            def read(): return json.loads(sys.stdin.readline())
            def emit(x): print(json.dumps(x), flush=True)
            read(); emit({'id':1,'result':{}})
            read(); read(); emit({'id':2,'result':{'thread':{'id':'test-thread'}}})
            read(); emit({'id':3,'result':{'turn':{'id':'test-turn'}}})
            emit({'id':91,'method':'item/commandExecution/requestApproval','params':{}})
            response = read()
            assert response['id'] == 91 and 'error' in response and 'result' not in response
            open(\(String(reflecting: marker.path)), 'w').write('denied')
            emit({'method':'turn/completed','params':{'turn':{'status':'failed'}}})
            """
            try source.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let dispatcher = CodexTaskDispatcher(executablePath: script.path)
            _ = try await dispatcher.send(prompt: "测试审批", workingDirectory: directory)
            try await Task.sleep(nanoseconds: 500_000_000)
            TestCase.expectEqual(FileManager.default.fileExists(atPath: marker.path), true)
        }
    }
}
