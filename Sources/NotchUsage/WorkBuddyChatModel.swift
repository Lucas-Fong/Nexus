import Foundation
import NotchUsageCore
import SwiftUI

@MainActor
final class WorkBuddyCardModel: ObservableObject {
    @Published var state: WorkBuddyConnectionState = .unchecked {
        didSet {
            switch state {
            case .available: conversation.modelName = state.cardText
            case .checking: break
            case .unchecked, .unavailable: conversation.modelName = nil
            }
        }
    }

    let conversation = ChatModelDispatchModel()
    private lazy var runner = WorkBuddyChatRunner()
    private var sessionID: UUID?
    private var sessionModel: String?
    private var control: WorkBuddyChatControl?
    private var resetAfterStop = false

    var replyStatus: String? {
        if conversation.isStopping { return "正在停止…" }
        if let error = conversation.errorMessage { return error }
        if conversation.isSending {
            return conversation.turns.last?.reply.isEmpty == false ? "CodeBuddy 正在回复…" : "正在等待 CodeBuddy 回复…"
        }
        if let turn = conversation.turns.last, turn.completed {
            return turn.reply.isEmpty ? "已完成，未返回文本" : "可以继续追问"
        }
        return nil
    }

    func send(_ prompt: String, defaultModel: String?) -> Bool {
        guard control == nil, conversation.modelName != nil,
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return false }

        let directory = NexusEdition.current.dataDirectory(in: support)
            .appendingPathComponent("WorkBuddy", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
        } catch {
            conversation.errorMessage = "无法创建 CodeBuddy 对话目录"
            return false
        }

        let resuming = sessionID != nil
        let identifier = sessionID ?? UUID()
        let model = resuming ? sessionModel : defaultModel
        let control = WorkBuddyChatControl()
        self.control = control
        if let last = conversation.turns.last, !last.completed, last.prompt == prompt {
            conversation.turns.removeLast()
        }
        conversation.turns.append(ChatModelTurn(prompt: prompt))
        let index = conversation.turns.count - 1
        conversation.isSending = true
        conversation.errorMessage = nil

        Task {
            defer {
                self.control = nil
                conversation.isSending = false
                conversation.isStopping = false
                if resetAfterStop {
                    resetAfterStop = false
                    reset()
                }
            }
            do {
                for try await event in runner.chat(
                    prompt: prompt, directory: directory, sessionID: identifier, resuming: resuming, model: model, control: control
                ) {
                    switch event {
                    case .delta(let text):
                        conversation.turns[index].reply += text
                    case .completed(let text):
                        conversation.turns[index].reply = text
                        conversation.turns[index].completed = true
                        sessionID = identifier
                        sessionModel = model
                    }
                }
            } catch {
                conversation.errorMessage = (error as? WorkBuddyChatError)?.errorDescription
                    ?? "CodeBuddy 回复中断，可以重试"
            }
        }
        return true
    }

    func stop() {
        guard let control else { return }
        conversation.isStopping = true
        control.stop()
    }

    func reset() {
        if control != nil {
            resetAfterStop = true
            stop()
            return
        }
        sessionID = nil
        sessionModel = nil
        conversation.turns = []
        conversation.errorMessage = nil
    }
}
