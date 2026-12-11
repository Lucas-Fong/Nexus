import Foundation
import NotchUsageCore

enum ChatModelTests {
    @MainActor
    static func run() {
        TestCase.run("模型接口保留路径，仅允许 HTTPS 或本机 HTTP") {
            let preset = try ChatModelConfiguration(provider: .deepSeek, baseURL: "https://elsewhere.example",
                                                    model: " deepseek-flash ", apiKey: " test-key ")
            TestCase.expectEqual(preset.endpoint.absoluteString, "https://api.deepseek.com/chat/completions")
            TestCase.expectEqual(preset.model, "deepseek-flash")
            let local = try ChatModelConfiguration(provider: .custom, baseURL: "http://127.0.0.1:11434/v1/",
                                                   model: "local", apiKey: "")
            TestCase.expectEqual(local.endpoint.absoluteString, "http://127.0.0.1:11434/v1/chat/completions")
            let full = try ChatModelConfiguration(provider: .custom, baseURL: local.endpoint.absoluteString,
                                                  model: "local", apiKey: "")
            TestCase.expectEqual(full.endpoint, local.endpoint)
            let ipv6 = try ChatModelConfiguration(provider: .custom, baseURL: "http://[::1]:11434/v1",
                                                  model: "local", apiKey: "")
            TestCase.expectEqual(ipv6.endpoint.absoluteString, "http://[::1]:11434/v1/chat/completions")
            for url in ["http://example.com/v1", "https://user@example.com/v1", "https://example.com/v1?key=secret"] {
                TestCase.expectEqual(
                    try? ChatModelConfiguration(provider: .custom, baseURL: url, model: "local", apiKey: ""), nil
                )
            }
        }

        TestCase.run("选择模型前可凭 Key 拉取对应服务的模型列表") {
            let deepSeek = try ChatModelConnection(provider: .deepSeek, baseURL: "", apiKey: "fixture")
            let gpt = try ChatModelConnection(provider: .openAI, baseURL: "", apiKey: "fixture")
            let custom = try ChatModelConnection(
                provider: .custom, baseURL: "https://example.com/proxy/v1/chat/completions/", apiKey: ""
            )
            for (connection, endpoint) in [
                (deepSeek, "https://api.deepseek.com/models"),
                (gpt, "https://api.openai.com/v1/models"),
                (custom, "https://example.com/proxy/v1/models"),
            ] {
                let request = ChatModelClient.modelListRequest(connection: connection)
                TestCase.expectEqual(request.url?.absoluteString, endpoint)
                TestCase.expectEqual(request.httpMethod, "GET")
                TestCase.expectEqual(request.httpBody, nil)
                TestCase.expectEqual(request.value(forHTTPHeaderField: "Authorization"),
                                     connection.provider == .custom ? nil : "Bearer fixture")
            }
        }

        TestCase.run("获取模型沿用同一接口的已保存密钥") {
            let previous = try ChatModelConnection(
                provider: .custom, baseURL: "https://example.com/v1", apiKey: "fixture"
            )
            let same = try ChatModelConnection(
                provider: .custom, baseURL: "https://example.com/v1/chat/completions", apiKey: "", reusing: previous
            )
            let different = try ChatModelConnection(
                provider: .custom, baseURL: "https://elsewhere.example/v1", apiKey: "", reusing: previous
            )
            TestCase.expectEqual(same.apiKey, "fixture")
            TestCase.expectEqual(different.apiKey, nil)
        }

        TestCase.run("模型请求包含完整历史，待办识别不声明工具") {
            let config = try ChatModelConfiguration(provider: .deepSeek, baseURL: "",
                                                    model: "deepseek-flash", apiKey: "test-key")
            let messages: [ChatModelMessage] = [
                .init(role: .user, content: "第一问"), .init(role: .assistant, content: "第一答"),
                .init(role: .user, content: "第二问"),
            ]
            let request = try ChatModelClient.request(configuration: config, messages: messages, streaming: true)
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            TestCase.expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
            TestCase.expectEqual(body?["stream"] as? Bool, true)
            TestCase.expectEqual((body?["messages"] as? [[String: String]])?.compactMap { $0["content"] },
                                 ["第一问", "第一答", "第二问"])
            TestCase.expectEqual(body?["thinking"] as? [String: String], ["type": "disabled"])
            TestCase.expectEqual(body?["tools"] == nil, true)
        }

        TestCase.run("GPT 预设使用 OpenAI 接口并接受用户填写的模型和令牌") {
            let config = try ChatModelConfiguration(provider: .openAI, baseURL: "",
                                                    model: "gpt-test", apiKey: "test-token")
            let request = try ChatModelClient.request(configuration: config,
                                                       messages: [.init(role: .user, content: "测试")],
                                                       streaming: false, maxTokens: 256)
            TestCase.expectEqual(request.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
            TestCase.expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            TestCase.expectEqual(body?["model"] as? String, "gpt-test")
            TestCase.expectEqual(body?["max_completion_tokens"] as? Int, 256)
            TestCase.expectEqual(body?["max_tokens"] == nil, true)
            TestCase.expectEqual(body?["thinking"] == nil, true)
        }

        TestCase.run("流式回复只拼接正文并识别完整结束") {
            var stream = ChatModelStream()
            TestCase.expectEqual(try stream.consume(": keep-alive"), nil)
            TestCase.expectEqual(try stream.consume(#"data: {"choices":[{"delta":{"reasoning_content":"隐藏"}}]}"#), nil)
            TestCase.expectEqual(try stream.consume(#"data: {"choices":[{"delta":{"content":"你好"}}]}"#), "你好")
            TestCase.expectEqual(try? stream.result(), nil)
            TestCase.expectEqual(try stream.consume(#"data: {"choices":[{"delta":{"content":"！"},"finish_reason":"stop"}]}"#), "！")
            TestCase.expectEqual(try stream.consume("data: [DONE]"), nil)
            TestCase.expectEqual(stream.isDone, true)
            TestCase.expectEqual(try stream.result(), "你好！")
        }

        TestCase.run("切换接口时旧密钥不会带入新接口") {
            let original = try ChatModelConfiguration(provider: .deepSeek, baseURL: "",
                                                       model: "deepseek-flash", apiKey: "test-key")
            let same = try ChatModelConfiguration(provider: .deepSeek, baseURL: "",
                                                   model: "deepseek-v4-pro", apiKey: "", reusing: original)
            TestCase.expectEqual(same.apiKey, "test-key")
            let changed = try ChatModelConfiguration(provider: .custom, baseURL: "https://example.com/v1",
                                                      model: "new", apiKey: "", reusing: original)
            TestCase.expectEqual(changed.apiKey, nil)
            TestCase.expectEqual(try? ChatModelConfiguration(provider: .deepSeek, baseURL: "",
                                                               model: "deepseek-flash", apiKey: ""), nil)
        }

        TestCase.run("旧 DSH 选项迁移到 AI 对话的模型开关与排序") {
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
            TestCase.expectEqual(decoded.chatModelComposerEnabled, false)
            TestCase.expectEqual(decoded.sectionOrder, [.tickTick, .aiChat, .quickCapture, .calendar])
            TestCase.expectEqual(decoded.conversationOrder, [.chatModel, .codex, .workBuddy, .muse, .dsh, .navi])

            var preferences = decoded
            preferences.chatModelComposerEnabled = true
            preferences.workBuddyStatusEnabled = false
            TestCase.expectEqual(preferences.visibleConversationSources, [.chatModel])
            TestCase.expectEqual(preferences.canShowTranscript(.chatModel, preferred: nil), true)
        }

        TestCase.run("模型配置文件只有当前用户可读写") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = ChatModelConfigurationStore(directory: directory)
            let configuration = try ChatModelConfiguration(provider: .custom, baseURL: "http://localhost:11434/v1",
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
