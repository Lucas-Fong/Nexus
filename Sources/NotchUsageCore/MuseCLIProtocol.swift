import Foundation

public struct MuseCLIRequest: Encodable, Sendable {
    public enum Action: Sendable {
        case openMainChat
        case send(String)
    }

    public let id: Int
    private let action: Action

    public init(id: Int, action: Action) {
        self.id = id
        self.action = action
    }

    private enum CodingKeys: String, CodingKey { case id, method, params }
    private enum ParameterKeys: String, CodingKey { case session_id, limit, text }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        var params = container.nestedContainer(keyedBy: ParameterKeys.self, forKey: .params)
        switch action {
        case .openMainChat:
            try container.encode("open", forKey: .method)
            try params.encodeNil(forKey: .session_id)
            try params.encode(30, forKey: .limit)
        case .send(let message):
            try container.encode("send", forKey: .method)
            try params.encode(message, forKey: .text)
        }
    }

    public func line() throws -> Data {
        var data = try JSONEncoder().encode(self)
        data.append(10)
        return data
    }
}

public struct MuseCLIRecord: Decodable, Sendable {
    public struct Message: Decodable, Equatable, Identifiable, Sendable {
        public enum Role: String, Decodable, Sendable { case user, assistant }

        private let messageID: String?
        public let sequence: Int?
        public let role: Role
        public let text: String
        public let isFinal: Bool
        public var id: String { messageID ?? sequence.map { "seq:\($0)" } ?? "" }

        private enum CodingKeys: String, CodingKey {
            case messageID = "id"
            case sequence = "seq"
            case role, text
            case isFinal = "final"
        }
    }

    public struct Chat: Decodable, Sendable {
        public let isMainChat: Bool

        private enum CodingKeys: String, CodingKey { case session_id }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            isMainChat = values.contains(.session_id) && (try? values.decodeNil(forKey: .session_id)) == true
        }
    }

    public struct Result: Decodable, Sendable {
        public let chat: Chat?
        public let messages: [Message]?
        public let sent: Bool?
    }

    public struct Failure: Decodable, Sendable {
        public let kind: String
        private let message: String?
        private let status: Int?

        private enum CodingKeys: String, CodingKey { case kind, message, status }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            kind = try values.decode(String.self, forKey: .kind)
            message = try? values.decode(String.self, forKey: .message)
            status = try? values.decode(Int.self, forKey: .status)
        }

        func diagnostic(at stage: MuseConnectionIssue.Stage) -> MuseConnectionIssue {
            .classify(message, kind: kind, status: status, at: stage)
        }
    }

    public struct EventData: Decodable, Sendable {
        public let isMainChat: Bool
        public let message: Message?
        public let version: String?
        public let demo: Bool?
        public let state: String?
        public let replied: Bool?
        private let detail: String?

        private enum CodingKeys: String, CodingKey {
            case session_id, message, version, demo, state, replied, detail
        }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            isMainChat = values.contains(.session_id) && (try? values.decodeNil(forKey: .session_id)) == true
            message = try values.decodeIfPresent(Message.self, forKey: .message)
            version = try values.decodeIfPresent(String.self, forKey: .version)
            demo = try values.decodeIfPresent(Bool.self, forKey: .demo)
            state = try values.decodeIfPresent(String.self, forKey: .state)
            replied = try values.decodeIfPresent(Bool.self, forKey: .replied)
            detail = try? values.decode(String.self, forKey: .detail)
        }

        func connectionDiagnostic(at stage: MuseConnectionIssue.Stage) -> MuseConnectionIssue {
            .classify(detail, kind: state == "auth_needed" ? "auth" : nil, at: stage, fallback: .offline)
        }
    }

    public let id: Int?
    public let result: Result?
    public let error: Failure?
    public let event: String?
    public let data: EventData?
}

public struct MuseCLITranscript: Equatable, Sendable {
    public private(set) var messages: [MuseCLIRecord.Message] = []

    public init() {}

    public mutating func merge(_ updates: [MuseCLIRecord.Message]) {
        for message in updates where !message.id.isEmpty && !message.text.isEmpty {
            if let index = messages.firstIndex(where: { $0.id == message.id }) {
                if !messages[index].isFinal || message.isFinal { messages[index] = message }
            } else {
                messages.append(message)
            }
        }
        if messages.count > 100 { messages.removeFirst(messages.count - 100) }
    }
}
