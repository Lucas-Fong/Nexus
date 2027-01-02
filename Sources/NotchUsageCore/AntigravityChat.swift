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

package enum AntigravityCLIIncompleteReply: Equatable, Sendable {
    case loginRequired, unsupportedArguments, nonzeroExit(Int32)
    case unrecognizedOutput, sourceRejected, missingSession, missingCompletion, missingReply

    package var detail: String {
        switch self {
        case .loginRequired: "agy 提示需要登录 Antigravity。"
        case .unsupportedArguments: "agy 拒绝了当前对话参数。"
        case let .nonzeroExit(status): "agy 异常退出（退出码 \(status)）。"
        case .unrecognizedOutput: "agy 的对话输出无法解析。"
        case .sourceRejected: "agy 返回了对话失败状态。"
        case .missingSession: "agy 退出时未返回可确认的会话 ID。"
        case .missingCompletion: "agy 退出时未返回可识别的完成事件。"
        case .missingReply: "agy 返回了完成事件，但未收到回复正文。"
        }
    }
}

package struct AntigravityCLIStream: Sendable {
    private enum Terminal: Equatable, Sendable { case success, cancelled, failure }
    private enum AgyEvent: String, CaseIterable {
        case initialize = "init"
        case stepUpdate = "step_update"
        case result
    }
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
        let id = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.utf8.count <= 128,
              id.range(of: #"\A[A-Za-z0-9][A-Za-z0-9_.:-]*\z"#, options: .regularExpression) != nil else { return nil }
        return UUID(uuidString: id)?.uuidString.lowercased() ?? id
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
        let previousID = sessionID
        let previousReply = reply

        if let type = event["type"] as? String {
            try consumeTyped(type, event: event)
        } else if let marker = event["event"] {
            let named = (marker as? String).flatMap { AgyEvent(rawValue: $0.lowercased()) }
            let payloads = AgyEvent.allCases.filter { event[$0.rawValue] != nil }
            if payloads.count == 1, let kind = payloads.first, named == kind || marker is NSNumber {
                try consumeAgy(kind, envelope: event)
            } else if named != nil || !payloads.isEmpty {
                hadInvalidLine = true
            }
        } else {
            hadInvalidLine = true
        }
        return sessionID != previousID || reply != previousReply
    }

    private mutating func consumeTyped(_ type: String, event: [String: Any]) throws {
        let subtype = event["subtype"] as? String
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
    }

    private mutating func consumeAgy(_ kind: AgyEvent, envelope: [String: Any]) throws {
        let payload = envelope[kind.rawValue]
        let fields = payload as? [String: Any] ?? [:]
        switch kind {
        case .initialize:
            try observeSession(in: envelope, fields)
        case .stepUpdate:
            let step = fields["step"] as? [String: Any] ?? fields
            try observeSession(in: envelope, fields, step)
            if let text = Self.stepReply(step) {
                try updateReply(text.content, delta: text.isDelta)
            }
        case .result:
            try observeSession(in: envelope, fields)
            let records = [envelope, fields]
            let statuses = records.flatMap { record in
                ["status", "subtype"].compactMap { key in
                    (record[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                }
            }
            if statuses.contains(where: { ["cancelled", "canceled", "interrupted"].contains($0) })
                || records.contains(where: { $0["cancelled"] as? Bool == true || $0["canceled"] as? Bool == true }) {
                terminal = .cancelled
            } else if payload as? Bool == false || records.contains(where: Self.resultFailed)
                        || statuses.contains(where: { !["success", "succeeded", "completed", "complete", "done", "ok"].contains($0) }) {
                terminal = .failure
            } else {
                if let text = Self.answerText(payload) {
                    try updateReply(text, delta: false, final: true)
                }
                terminal = .success
            }
        }
    }

    private static func stepReply(_ step: [String: Any]) -> (content: String, isDelta: Bool)? {
        let responseKeys = ["planner_response", "plannerResponse", "assistant_response", "assistantResponse",
                            "assistant_message", "assistantMessage"]
        let response = responseKeys.lazy.compactMap { step[$0] }.first
        let role = step["role"] as? String
        let kind = (step["type"] as? String ?? step["stepType"] as? String)?.lowercased()
        guard response != nil || role == "assistant" || role == "model"
                || kind == "planner_response" || kind == "cortex_step_type_planner_response" else { return nil }
        let body = response ?? step
        if let object = body as? [String: Any], let delta = answerText(object["delta"]) {
            return (delta, true)
        }
        return answerText(body).map { ($0, (body as? [String: Any])?["delta"] as? Bool == true) }
    }

    private static func answerText(_ value: Any?, depth: Int = 0) -> String? {
        if let text = value as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        }
        if let blocks = value as? [[String: Any]] {
            let parts = blocks.compactMap { block -> String? in
                guard let type = block["type"] as? String, ["text", "output_text"].contains(type) else { return nil }
                return block["text"] as? String
            }
            let text = parts.joined()
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        }
        guard depth < 3, let object = value as? [String: Any] else { return nil }
        if let role = object["role"] as? String, role != "assistant" && role != "model" { return nil }
        let keys = ["final_response", "finalResponse", "response", "output", "answer", "reply", "text", "content", "message", "result"]
        return keys.lazy.compactMap { answerText(object[$0], depth: depth + 1) }.first
    }

    private static func resultFailed(_ fields: [String: Any]) -> Bool {
        if fields["is_error"] as? Bool == true || fields["isError"] as? Bool == true || fields["success"] as? Bool == false {
            return true
        }
        if let errors = fields["errors"] as? [Any], !errors.isEmpty { return true }
        guard let error = fields["error"], !(error is NSNull) else { return false }
        if let message = error as? String { return !message.isEmpty }
        return (error as? Bool) ?? true
    }

    package func outcome(exitStatus: Int32?, requestedStop: Bool) -> AntigravityCLIOutcome {
        if sessionID != nil && !hadInvalidLine && !sawSessionMismatch {
            if terminal == .success, exitStatus == 0, !reply.isEmpty { return .completed }
            if terminal == .cancelled, exitStatus != nil { return .sourceStopped }
        }
        return requestedStop ? .locallyStopped : .unconfirmed
    }

    var hasTerminalEvent: Bool { terminal != nil }

    package func incompleteReply(exitStatus: Int32?, standardError: Data) -> AntigravityCLIIncompleteReply {
        if let exitStatus, exitStatus != 0 {
            let error = String(decoding: standardError, as: UTF8.self).lowercased()
            if ["authentication required", "login required", "not logged in", "please log in",
                "please sign in", "请先登录"].contains(where: error.contains) {
                return .loginRequired
            }
            if ["unknown flag", "unknown option", "flag provided but not defined", "unrecognized argument",
                "flag needs an argument"].contains(where: error.contains) {
                return .unsupportedArguments
            }
            return .nonzeroExit(exitStatus)
        }
        if hadInvalidLine { return .unrecognizedOutput }
        if terminal == .failure { return .sourceRejected }
        if sessionID == nil { return .missingSession }
        if terminal != .success { return .missingCompletion }
        return .missingReply
    }

    package func diagnostic(exitStatus: Int32?, requestedStop: Bool,
                            issue: AntigravityCLIIncompleteReply? = nil) -> String {
        let identity = if sawSessionMismatch {
            "标识冲突"
        } else if sessionID == nil {
            "未识别"
        } else {
            expectedID == nil ? "已识别新会话" : "与续接请求一致"
        }
        var lines = ["退出码 \(exitStatus.map { String($0) } ?? "未获取")",
                     "本机停止请求 \(requestedStop ? "有" : "无")",
                     "会话标识 \(identity)",
                     "回复正文 \(reply.isEmpty ? "未识别" : "已识别")"]
        if let issue { lines.append(issue.detail) }
        if hadInvalidLine { lines.append("发现无法解析或截断的输出行") }
        if eventShapes.isEmpty { lines.append("未读取到结构化事件") }
        lines.append(contentsOf: eventShapes)
        return lines.joined(separator: "\n")
    }

    private mutating func recordShape(of event: [String: Any]) {
        let tags = ["type", "event", "subtype", "status", "role"].compactMap { key -> String? in
            guard let raw = event[key] as? String, Self.isFieldName(raw) else { return nil }
            return "\(key)=\(raw)"
        }
        var fields = ["字段 " + Self.fieldNames(in: event)]
        for key in ["message", "event", "delta", "data", "params", "init", "step_update", "result"] {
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
        if let update = event["step_update"] as? [String: Any], let step = update["step"] as? [String: Any] {
            fields.append("step_update.step.\(Self.fieldNames(in: step, separator: " step_update.step."))")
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

    private mutating func observeSession(in events: [String: Any]...) throws {
        guard terminal == nil else { throw AntigravityCLIError.invalidOutput }
        var observed = sessionID
        for event in events {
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
