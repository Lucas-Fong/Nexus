import Foundation
import NotchUsageCore

@MainActor
enum CodexModelCatalogTests {
    static func run() async {
        await TestCase.run("Codex 模型目录按账号返回的顺序分页，排除隐藏项和重复模型") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let script = directory.appendingPathComponent("codex")
            try """
            #!/usr/bin/python3
            import json, sys
            def read(): return json.loads(sys.stdin.readline())
            def emit(x): print(json.dumps(x), flush=True)
            def model(slug, name, hidden=False):
                return {'id': 'preset-'+slug, 'model': slug, 'displayName': name, 'hidden': hidden}
            assert read()['method'] == 'initialize'
            emit({'id':1,'result':{}})
            assert read()['method'] == 'initialized'
            request = read()
            assert request['method'] == 'model/list' and not request['params']['includeHidden']
            emit({'id':request['id'],'result':{'data':[model('fast','Fast'), model('hidden','Hidden',True)],'nextCursor':'page-2'}})
            request = read()
            assert request['method'] == 'model/list' and request['params']['cursor'] == 'page-2'
            emit({'id':request['id'],'result':{'data':[model('fast','Duplicate'), model('balanced','Balanced')],'nextCursor':None}})
            """.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

            let options = try await CodexModelCatalog(executablePath: script.path).fetch()
            TestCase.expectEqual(options.map(\.id), ["fast", "balanced"])
            TestCase.expectEqual(options.map(\.displayName), ["Fast", "Balanced"])
            let selected = WorkspaceModelSelection(id: "fast", options: options)
            TestCase.expectEqual(selected.status(isLoading: false, failed: false), "已指定")
            TestCase.expectEqual(selected.status(isLoading: false, failed: true), "读取失败")
            TestCase.expectEqual(selected.option?.id, "fast")
            TestCase.expectEqual(selected.label, "Fast")
        }
    }
}
