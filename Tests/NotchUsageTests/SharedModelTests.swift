import Foundation
import NotchUsageCore

enum SharedModelTests {
    @MainActor
    static func run() {
        TestCase.run("模型接口保留路径，仅允许 HTTPS 或本机 HTTP") {
            let preset = try SharedModelConfiguration(provider: .deepSeek, baseURL: "https://elsewhere.example",
                                                    model: " deepseek-flash ", apiKey: " test-key ")
            TestCase.expectEqual(preset.endpoint.absoluteString, "https://api.deepseek.com/chat/completions")
            TestCase.expectEqual(preset.model, "deepseek-flash")
            let local = try SharedModelConfiguration(provider: .custom, baseURL: "http://127.0.0.1:11434/v1/",
                                                   model: "local", apiKey: "")
            TestCase.expectEqual(local.endpoint.absoluteString, "http://127.0.0.1:11434/v1/chat/completions")
            let full = try SharedModelConfiguration(provider: .custom, baseURL: local.endpoint.absoluteString,
                                                  model: "local", apiKey: "")
            TestCase.expectEqual(full.endpoint, local.endpoint)
            let ipv6 = try SharedModelConfiguration(provider: .custom, baseURL: "http://[::1]:11434/v1",
                                                  model: "local", apiKey: "")
            TestCase.expectEqual(ipv6.endpoint.absoluteString, "http://[::1]:11434/v1/chat/completions")
            for url in ["http://example.com/v1", "https://user@example.com/v1", "https://example.com/v1?key=secret"] {
                TestCase.expectEqual(
                    try? SharedModelConfiguration(provider: .custom, baseURL: url, model: "local", apiKey: ""), nil
                )
            }
        }

        TestCase.run("选择模型前可凭 Key 拉取对应服务的模型列表") {
            let deepSeek = try SharedModelConnection(provider: .deepSeek, baseURL: "", apiKey: "fixture")
            let gpt = try SharedModelConnection(provider: .openAI, baseURL: "", apiKey: "fixture")
            let custom = try SharedModelConnection(
                provider: .custom, baseURL: "https://example.com/proxy/v1/chat/completions/", apiKey: ""
            )
            for (connection, endpoint) in [
                (deepSeek, "https://api.deepseek.com/models"),
                (gpt, "https://api.openai.com/v1/models"),
                (custom, "https://example.com/proxy/v1/models"),
            ] {
                let request = SharedModelClient.modelListRequest(connection: connection)
                TestCase.expectEqual(request.url?.absoluteString, endpoint)
                TestCase.expectEqual(request.httpMethod, "GET")
                TestCase.expectEqual(request.httpBody, nil)
                TestCase.expectEqual(request.value(forHTTPHeaderField: "Authorization"),
                                     connection.provider == .custom ? nil : "Bearer fixture")
            }
        }

        TestCase.run("获取模型沿用同一接口的已保存密钥") {
            let previous = try SharedModelConnection(
                provider: .custom, baseURL: "https://example.com/v1", apiKey: "fixture"
            )
            let same = try SharedModelConnection(
                provider: .custom, baseURL: "https://example.com/v1/chat/completions", apiKey: "", reusing: previous
            )
            let different = try SharedModelConnection(
                provider: .custom, baseURL: "https://elsewhere.example/v1", apiKey: "", reusing: previous
            )
            TestCase.expectEqual(same.apiKey, "fixture")
            TestCase.expectEqual(different.apiKey, nil)
        }

        TestCase.run("待办识别仅发送本次提示，不附带会话、工具或流式请求") {
            let config = try SharedModelConfiguration(provider: .deepSeek, baseURL: "",
                                                       model: "deepseek-flash", apiKey: "test-key")
            let prompt = TaskContentRecognition.prompt(for: "明天提交计划")
            let request = try SharedModelClient.request(configuration: config, prompt: prompt)
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            TestCase.expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
            TestCase.expectEqual(body?["stream"] as? Bool, false)
            TestCase.expectEqual(body?["messages"] as? [[String: String]], [["role": "user", "content": prompt]])
            TestCase.expectEqual(body?["thinking"] as? [String: String], ["type": "disabled"])
            TestCase.expectEqual(body?["tools"] == nil, true)
        }

        TestCase.run("GPT 预设使用 OpenAI 接口并接受用户填写的模型和令牌") {
            let config = try SharedModelConfiguration(provider: .openAI, baseURL: "",
                                                    model: "gpt-test", apiKey: "test-token")
            let request = try SharedModelClient.request(configuration: config,
                                                       prompt: "测试", maxTokens: 256)
            TestCase.expectEqual(request.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
            TestCase.expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            TestCase.expectEqual(body?["model"] as? String, "gpt-test")
            TestCase.expectEqual(body?["max_completion_tokens"] as? Int, 256)
            TestCase.expectEqual(body?["max_tokens"] == nil, true)
            TestCase.expectEqual(body?["thinking"] == nil, true)
        }

        TestCase.run("切换接口时旧密钥不会带入新接口") {
            let original = try SharedModelConfiguration(provider: .deepSeek, baseURL: "",
                                                       model: "deepseek-flash", apiKey: "test-key")
            let same = try SharedModelConfiguration(provider: .deepSeek, baseURL: "",
                                                   model: "deepseek-v4-pro", apiKey: "", reusing: original)
            TestCase.expectEqual(same.apiKey, "test-key")
            let changed = try SharedModelConfiguration(provider: .custom, baseURL: "https://example.com/v1",
                                                      model: "new", apiKey: "", reusing: original)
            TestCase.expectEqual(changed.apiKey, nil)
            TestCase.expectEqual(try? SharedModelConfiguration(provider: .deepSeek, baseURL: "",
                                                               model: "deepseek-flash", apiKey: ""), nil)
        }

        TestCase.run("旧 DSH 模型入口不会开启 DeepSeek Harness 或改变其顺序") {
            let data = Data("""
            {
              "codexUsageEnabled": false,
              "tickTickTasksEnabled": false,
              "quickAddEnabled": false,
              "appearance": "system",
              "applicationOrder": ["tickTick", "dsh", "codex"],
              "dshComposerEnabled": false
            }
            """.utf8)
            let decoded = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(decoded.dshChatEnabled, false)
            TestCase.expectEqual(decoded.sectionOrder, [.tickTick, .aiChat, .quickCapture, .calendar])
            TestCase.expectEqual(decoded.conversationOrder, [.codex, .workBuddy, .muse, .dsh, .navi, .antigravity])

            TestCase.expectEqual(decoded.visibleConversationSources, [.workBuddy])
        }

        TestCase.run("基础模型直接沿用旧配置，读取时不改写凭证文件") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("configuration.json")
            let old = Data(#"{"provider":"custom","baseURL":"http://localhost:8080/v1","model":"local","apiKey":"fixture"}"#.utf8)
            try old.write(to: file)
            let saved = SharedModelConfigurationStore(directory: directory).load()
            TestCase.expectEqual(saved?.model, "local")
            TestCase.expectEqual(saved?.apiKey, "fixture")
            TestCase.expectEqual(try Data(contentsOf: file), old)
            TestCase.expectEqual(SharedModelConfigurationStore().fileURL.path.hasSuffix("/Nexus/ChatModel/configuration.json"), true)
        }

        TestCase.run("模型配置文件只有当前用户可读写") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = SharedModelConfigurationStore(directory: directory)
            let configuration = try SharedModelConfiguration(provider: .custom, baseURL: "http://localhost:11434/v1",
                                                           model: "local", apiKey: "")
            try store.save(configuration)
            TestCase.expectEqual(store.load(), configuration)
            let attributes = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)
            TestCase.expectEqual(attributes[.posixPermissions] as? Int, 0o600)
            try store.remove()
            TestCase.expectEqual(store.load(), nil)
        }
    }
}
