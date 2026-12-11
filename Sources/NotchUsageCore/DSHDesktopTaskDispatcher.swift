import Foundation

/// DSH 桌面端的最小自动化边界。实现者必须只在用户已授权的辅助功能范围内
/// 对 DeepSeek Harness 执行显式的新建会话、输入和发送动作。
@MainActor
public protocol DSHDesktopAutomation: AnyObject {
    func isAccessibilityTrusted() -> Bool
    func isDesktopRunning() -> Bool
    func launchDesktop() -> Bool
    func waitForDesktopReady() async -> Bool
    func activateDesktop() -> Bool
    func createNewSession() async -> Bool
    func setComposerText(_ text: String) async -> Bool
    func isSendEnabled() -> Bool
    func sendMessage() -> Bool
    func findAndOpenSession(_ id: String) async -> DSHDesktopSessionSearch
    func refreshDesktopSessionList() async -> Bool
}

public enum DSHDesktopSessionSearch: Equatable, Sendable {
    case opened
    case missing
    case unavailable
}

public enum DSHDesktopHandoffOutcome: Equatable, Sendable {
    case opened
    case invalidSession
    case accessibilityPermissionRequired
    case desktopUnavailable
    case searchUnavailable
    case refreshDeferred
    case sessionNotFound
}

/// 把 Nexus 的任务投递给已经登录的 DeepSeek Harness 桌面端。
/// 不回退到 headless CLI：只有 DSH 桌面端真正接收并按下发送时才报告成功，
/// 这样消息会出现在用户当前可见的 DSH 会话列表，而非另一个后台会话。
@MainActor
public final class DSHDesktopTaskDispatcher {
    private let automation: any DSHDesktopAutomation

    public init(automation: any DSHDesktopAutomation) {
        self.automation = automation
    }

    public func openExistingSession(_ id: String) async -> DSHDesktopHandoffOutcome {
        guard id.hasPrefix("session-"), UUID(uuidString: String(id.dropFirst("session-".count))) != nil else {
            return .invalidSession
        }
        guard automation.isAccessibilityTrusted() else { return .accessibilityPermissionRequired }

        let alreadyRunning = automation.isDesktopRunning()
        if !alreadyRunning {
            guard automation.launchDesktop(), await automation.waitForDesktopReady() else {
                return .desktopUnavailable
            }
        }
        guard automation.activateDesktop() else { return .desktopUnavailable }

        switch await automation.findAndOpenSession(id) {
        case .opened: return .opened
        case .unavailable: return .searchUnavailable
        case .missing: break
        }

        // A running desktop can have a stale list for sessions created in another process.
        guard alreadyRunning else { return .sessionNotFound }
        guard await automation.refreshDesktopSessionList() else { return .refreshDeferred }
        switch await automation.findAndOpenSession(id) {
        case .opened: return .opened
        case .missing: return .sessionNotFound
        case .unavailable: return .searchUnavailable
        }
    }

    public func dispatch(task rawTask: String) async -> DSHDesktopDispatchOutcome {
        let task = rawTask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty else {
            return .failed("请输入要发送给 DSH 的消息")
        }
        guard automation.isAccessibilityTrusted() else {
            return .accessibilityPermissionRequired
        }

        if !automation.isDesktopRunning() {
            guard automation.launchDesktop(), await automation.waitForDesktopReady() else {
                return .desktopNotRunning
            }
        }

        guard automation.activateDesktop(), await automation.createNewSession() else {
            return .composerUnavailable
        }
        guard await automation.setComposerText(task) else {
            return .composerUnavailable
        }
        guard automation.isSendEnabled() else {
            return .modelNotReady
        }
        guard automation.sendMessage() else {
            return .failed("DSH 未确认发送操作")
        }
        return .delivered
    }
}
