import Foundation

package enum AntigravityConnection: Equatable {
    case unchecked, checking, available(String?), connected, unavailable(String)

    package var summary: AIConnectionSummary {
        switch self {
        case .unchecked: .init(.idle, "尚未检测", "检查本机 Antigravity CLI（agy）。")
        case .checking: .init(.checking, "检测中", "正在检查本机 agy 命令。")
        case let .available(version):
            .init(.available, "CLI 可调用", version.map { "Antigravity CLI \($0) · 发送消息后验证对话。" }
                  ?? "agy 可启动。发送消息后验证对话。")
        case .connected: .init(.connected, "已验证可对话", "agy 已在已确认的会话中完成一轮回复。")
        case .unavailable(let reason): .init(.warning, "连接不可用", reason)
        }
    }
}

package enum AntigravityCLIError: LocalizedError, Equatable, Sendable {
    case missingCLI, incompatibleCLI, launchFailed, invalidDirectory, invalidOutput, sessionMismatch, timedOut

    package var errorDescription: String? {
        switch self {
        case .missingCLI: "未找到 Antigravity CLI（agy）。请检查本机安装路径。"
        case .incompatibleCLI: "当前 agy 未提供 Nexus 需要的对话参数。"
        case .launchFailed: "无法启动 Antigravity CLI。"
        case .invalidDirectory: "无法创建 Antigravity 对话目录。"
        case .invalidOutput: "agy 返回了 Nexus 无法识别的回复。"
        case .sessionMismatch: "agy 返回的会话与本轮对话不符。"
        case .timedOut: "等待 agy 响应超时。"
        }
    }
}

package enum AntigravityCLIOutcome: Equatable, Sendable {
    case completed, sourceStopped, locallyStopped, unconfirmed
}

package struct AntigravityCLIStream: Sendable {
    private enum Terminal: Equatable, Sendable { case success, cancelled, failure }
    private static let maxLineBytes = 2_000_000

    private let expectedID: String?
    private let previousIDs: Set<String>
    private var terminal: Terminal?
    private var collectedReply = ""
    private var pendingLine = Data()
    private var eventShapes: [String] = []
    private var hadInvalidLine = false
    private var sawSessionMismatch = false
    package private(set) var sessionID: String?
    package var reply: String { sessionID == nil ? "" : collectedReply }

    package init(expectedID: String?, previousIDs: Set<String> = []) {
        self.expectedID = expectedID
        self.previousIDs = previousIDs
    }

    package static func sessionIdentifier(_ value: String) -> String? {
        guard value.utf8.count <= 128,
              value.range(of: #"\A[A-Za-z0-9][A-Za-z0-9_.:-]*\z"#, options: .regularExpression) != nil else { return nil }
        return UUID(uuidString: value)?.uuidString.lowercased() ?? value
    }

    package static func pastedSessionIdentifier(_ value: String) -> String? {
        sessionIdentifier(value.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    package mutating func receive(_ chunk: Data, onUpdate: (String, String) -> Void) throws {
        pendingLine.append(chunk)
        while let newline = pendingLine.firstIndex(of: 10) {
            let length = pendingLine.distance(from: pendingLine.startIndex, to: newline)
            guard length <= Self.maxLineBytes else {
                hadInvalidLine = true
                throw AntigravityCLIError.invalidOutput
            }
            let line = Data(pendingLine.prefix(upTo: newline))
            pendingLine.removeSubrange(...newline)
            if try consume(line), let sessionID { onUpdate(sessionID, reply) }
        }
        guard pendingLine.count <= Self.maxLineBytes else {
            hadInvalidLine = true
            throw AntigravityCLIError.invalidOutput
        }
    }

    package mutating func finishOutput(requestedStop: Bool, onUpdate: (String, String) -> Void) throws {
        guard !pendingLine.isEmpty else { return }
        let line = pendingLine
        pendingLine = Data()
        do {
            if try consume(line), let sessionID { onUpdate(sessionID, reply) }
        } catch AntigravityCLIError.invalidOutput where requestedStop && !hasTerminalEvent {
            // A local interrupt can leave the final NDJSON line incomplete.
        }
    }

    @discardableResult
    package mutating func consume(_ line: Data) throws -> Bool {
        if line.allSatisfy({ [9, 13, 32].contains($0) }) { return false }
        guard let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
            hadInvalidLine = true
            throw AntigravityCLIError.invalidOutput
        }
        recordShape(of: event)
        guard let type = event["type"] as? String else {
            hadInvalidLine = true
            return false
        }

        let subtype = event["subtype"] as? String
        let previousID = sessionID
        let previousReply = reply

        switch type {
        case let kind where kind == "init" || (kind == "system" && subtype == "init"):
            try observeSession(in: event)
        case "message" where event["role"] as? String == "assistant":
            try observeSession(in: event)
            if let text = event["content"] as? String {
                try updateReply(text, delta: event["delta"] as? Bool == true)
            }
        case "assistant":
            try observeSession(in: event)
            if let message = event["message"] as? [String: Any],
               (message["role"] as? String ?? "assistant") == "assistant",
               let blocks = message["content"] as? [[String: Any]] {
                let parts = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                try updateReply(parts.joined(separator: "\n"), delta: false)
            }
        case "stream_event":
            try observeSession(in: event)
            if let chunk = event["event"] as? [String: Any], chunk["type"] as? String == "content_block_delta",
               let delta = chunk["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
               let text = delta["text"] as? String {
                try updateReply(text, delta: true)
            }
        case "result":
            try observeSession(in: event)
            let status = event["status"] as? String ?? subtype
            if let status, ["cancelled", "canceled", "interrupted"].contains(status) {
                terminal = .cancelled
            } else if event["is_error"] as? Bool == true {
                terminal = .failure
            } else if ["success", "completed"].contains(status ?? "")
                        || (status == nil && event["is_error"] as? Bool == false) {
                if let final = event["result"] as? String, !final.isEmpty {
                    try updateReply(final, delta: false, final: true)
                }
                terminal = .success
            } else {
                terminal = .failure
            }
        default:
            break
        }
        return sessionID != previousID || reply != previousReply
    }

    package func outcome(exitStatus: Int32?, requestedStop: Bool) -> AntigravityCLIOutcome {
        if sessionID != nil && !hadInvalidLine && !sawSessionMismatch {
            if terminal == .success, exitStatus == 0, !reply.isEmpty { return .completed }
            if terminal == .cancelled, exitStatus != nil { return .sourceStopped }
        }
        return requestedStop ? .locallyStopped : .unconfirmed
    }

    var hasTerminalEvent: Bool { terminal != nil }

    package func diagnostic(exitStatus: Int32?, requestedStop: Bool) -> String {
        let identity = if sawSessionMismatch {
            "标识冲突"
        } else if sessionID == nil {
            "未识别"
        } else {
            expectedID == nil ? "已识别新会话" : "与续接请求一致"
        }
        var lines = ["退出码 \(exitStatus.map { String($0) } ?? "未获取")",
                     "本机停止请求 \(requestedStop ? "有" : "无")",
                     "会话标识 \(identity)"]
        if hadInvalidLine { lines.append("发现无法解析或截断的输出行") }
        if eventShapes.isEmpty { lines.append("未读取到结构化事件") }
        lines.append(contentsOf: eventShapes)
        return lines.joined(separator: "\n")
    }

    private mutating func recordShape(of event: [String: Any]) {
        let tags = ["type", "subtype", "status", "role"].compactMap { key -> String? in
            guard let raw = event[key] as? String, Self.isFieldName(raw) else { return nil }
            return "\(key)=\(raw)"
        }
        var fields = ["字段 " + Self.fieldNames(in: event)]
        for key in ["message", "event", "delta", "data", "params"] {
            guard let object = event[key] as? [String: Any] else { continue }
            fields.append("\(key).\(Self.fieldNames(in: object, separator: " \(key)."))")
        }
        if let wrapper = event["event"] as? [String: Any], let delta = wrapper["delta"] as? [String: Any] {
            fields.append("event.delta.\(Self.fieldNames(in: delta, separator: " event.delta."))")
        }
        if let message = event["message"] as? [String: Any],
           let content = (message["content"] as? [[String: Any]])?.first {
            fields.append("message.content[].\(Self.fieldNames(in: content, separator: " message.content[]."))")
        }
        let shape = (tags + fields).joined(separator: " · ")
        guard eventShapes.last != shape else { return }
        if eventShapes.count == 10 { eventShapes.remove(at: 1) }
        eventShapes.append(shape)
    }

    private static func fieldNames(in object: [String: Any], separator: String = " ") -> String {
        object.keys.filter(Self.isFieldName).sorted().prefix(20).joined(separator: separator)
    }

    private static func isFieldName(_ value: String) -> Bool {
        value.utf8.count <= 48 && value.range(of: #"\A[A-Za-z_][A-Za-z0-9_.-]*\z"#,
                                               options: .regularExpression) != nil
    }

    private mutating func observeSession(in event: [String: Any]) throws {
        guard terminal == nil else { throw AntigravityCLIError.invalidOutput }
        var observed = sessionID
        for key in ["session_id", "conversation_id", "sessionId", "conversationId"] {
            guard let value = event[key] else { continue }
            guard let raw = value as? String, let id = Self.sessionIdentifier(raw),
                  (observed ?? expectedID ?? id) == id,
                  expectedID != nil || !previousIDs.contains(id) else {
                sawSessionMismatch = true
                throw AntigravityCLIError.sessionMismatch
            }
            observed = id
        }
        sessionID = observed
    }

    private mutating func updateReply(_ text: String, delta: Bool, final: Bool = false) throws {
        guard terminal == nil, !text.isEmpty else { return }
        guard text.utf8.count + (delta ? collectedReply.utf8.count : 0) <= 2_000_000 else {
            throw AntigravityCLIError.invalidOutput
        }
        if delta {
            collectedReply += text
        } else if final || !collectedReply.hasPrefix(text) {
            collectedReply = text
        }
    }
}

package struct AntigravityChatSnapshot: Sendable {
    package struct Turn: Sendable {
        package let prompt: String
        package var reply: String

        package init(prompt: String, reply: String) {
            self.prompt = prompt
            self.reply = reply
        }
    }

    package let sessionID: String
    package let turns: [Turn]
    package let isGenerating: Bool

    package init(sessionID: String, turns: [Turn], isGenerating: Bool) {
        self.sessionID = sessionID
        self.turns = turns
        self.isGenerating = isGenerating
    }

    package var anchor: AntigravityChatAnchor {
        .init(sessionID: sessionID, prompts: turns.map(\.prompt))
    }

    package func isNewSession(after previousID: String) -> Bool {
        sessionID != previousID && turns.isEmpty && !isGenerating
    }
}

package struct AntigravityChatAnchor: Equatable, Sendable {
    package let sessionID: String
    private let prompts: [String]

    package init(sessionID: String, prompts: [String]) {
        self.sessionID = sessionID
        self.prompts = prompts.map(Self.normalized)
    }

    package func matches(_ snapshot: AntigravityChatSnapshot, allowingEarlierTurns: Bool = false) -> Bool {
        let actual = snapshot.anchor
        guard sessionID == actual.sessionID else { return false }
        if allowingEarlierTurns {
            return actual.prompts.suffix(prompts.count).elementsEqual(prompts)
        }
        return prompts == actual.prompts
    }

    package func preparing(_ prompt: String) -> AntigravityPendingSend {
        .init(before: self, after: .init(sessionID: sessionID, prompts: prompts + [prompt]), prompt: prompt)
    }

    package static func desktopSessionID(transcriptIdentifier: String?, panelIdentifier: String?) -> String? {
        func conversationID(from raw: String?, allowBareUUID: Bool) -> String? {
            guard let raw else { return nil }
            let prefixes = ["conversation-", "session-", "conversation:", "session:", "chat-session-"]
            if let prefix = prefixes.first(where: { raw.hasPrefix($0) }) {
                return UUID(uuidString: String(raw.dropFirst(prefix.count)))?.uuidString.lowercased()
            }
            return allowBareUUID ? UUID(uuidString: raw)?.uuidString.lowercased() : nil
        }
        let transcriptID = conversationID(from: transcriptIdentifier, allowBareUUID: true)
        let panelID = conversationID(from: panelIdentifier, allowBareUUID: false)
        if let transcriptID, let panelID, transcriptID != panelID { return nil }
        return transcriptID ?? panelID
    }

    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

package struct AntigravityPendingSend: Sendable {
    package enum Delivery: Equatable { case pending, confirmed, conflict }

    package let before: AntigravityChatAnchor
    package let after: AntigravityChatAnchor
    package let prompt: String

    package func delivery(in snapshot: AntigravityChatSnapshot) -> Delivery {
        if after.matches(snapshot) { return .confirmed }
        return before.matches(snapshot) ? .pending : .conflict
    }
}
