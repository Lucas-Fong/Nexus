import AppKit
import ApplicationServices
import Foundation
import NotchUsageCore
import OSLog

enum NaviDesktopError: LocalizedError {
    case permission, notRunning, noChat, busy, existingDraft, switched, couldNotStart, couldNotWrite, backgroundFocusChanged, notConfirmed

    var errorDescription: String? {
        switch self {
        case .permission: "请在「系统设置 → 隐私与安全性 → 辅助功能」允许 Nexus"
        case .notRunning: "请打开 Navi 并登录，再回到 Nexus"
        case .noChat: "Navi 的聊天控件暂不可用。请检查 Navi 是否已登录并显示主窗口"
        case .busy: "Navi 正在处理另一轮。请等它完成，再回到 Nexus 发送"
        case .existingDraft: "Navi 里有未发送的草稿，请先处理后再发送"
        case .switched: "Navi 已切到其他会话。请打开原会话，或在 Nexus 发起新对话"
        case .couldNotStart: "Navi 未能创建新对话"
        case .couldNotWrite: "Navi 未接受后台输入，消息已保留在 Nexus"
        case .backgroundFocusChanged: "Navi 请求切换到前台，消息已保留在 Nexus"
        case .notConfirmed: "Navi 未确认发送。请先查看 Navi 的会话记录"
        }
    }
}

/// Uses targeted accessibility actions. No application activation, synthetic keyboard events or clipboard access.
actor NaviDesktopBridge {
    static let bundleIdentifier = "ai.entverse.navi"
    private let logger = Logger(subsystem: "com.lucasfong.codex-notch", category: "NaviChat")

    struct Anchor: Sendable {
        let count: Int
        let prompt: String

        func matches(_ transcript: NaviDesktopTranscript) -> Bool {
            transcript.matches(turnCount: count, latestPrompt: prompt)
        }
    }

    private struct Chat {
        let interface: AXUIElement
        let region: AXUIElement
        let input: AXUIElement
        let send: AXUIElement?
        let stop: AXUIElement?
    }

    @MainActor
    static func availability() -> NaviDesktopAvailability {
        NaviDesktopAvailability(
            installed: NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) != nil,
            trusted: AXIsProcessTrusted(),
            running: !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
        )
    }

    func checkConnection() async throws {
        let pid = try await naviPID()
        _ = try chat(pid)
    }

    static func requestPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func send(_ prompt: String, after anchor: Anchor?) async throws -> Anchor {
        let pid = try await naviPID()
        var chat = try await foregroundChecked("locate", pid: pid) { try self.chat(pid) }
        guard chat.stop == nil else { throw NaviDesktopError.busy }
        guard normalized(draft(in: chat.input)).isEmpty else { throw NaviDesktopError.existingDraft }
        if let anchor {
            guard anchor.matches(transcript(in: chat)) else { throw NaviDesktopError.switched }
        } else {
            guard let newChat = find(in: chat.interface, limit: 180, where: { self.button($0, "新对话") }) else {
                throw NaviDesktopError.couldNotStart
            }
            guard await foregroundChecked("new", pid: pid, operation: { self.press(newChat) }) else {
                throw NaviDesktopError.couldNotStart
            }
            var opened = false
            for _ in 0..<16 {
                try await Task.sleep(for: .milliseconds(150))
                if let refreshed = try? self.chat(pid), refreshed.stop == nil,
                   transcript(in: refreshed).turns.isEmpty, normalized(draft(in: refreshed.input)).isEmpty {
                    chat = refreshed
                    opened = true
                    break
                }
            }
            guard opened else { throw NaviDesktopError.couldNotStart }
        }

        let expected = Anchor(count: (anchor?.count ?? 0) + 1, prompt: prompt)
        let composer = chat.input
        let wasForeground = await isForeground(pid)
        let focused = await foregroundChecked("focus composer", pid: pid) {
            AXUIElementSetAttributeValue(composer, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
        }
        logger.notice("Navi composer AX focus accepted=\(focused)")
        let isNowForeground = await isForeground(pid)
        guard wasForeground || !isNowForeground else { throw NaviDesktopError.backgroundFocusChanged }

        let wrote = await foregroundChecked("input", pid: pid) {
            AXUIElementSetAttributeValue(composer, kAXValueAttribute as CFString, prompt as CFString) == .success
        }
        guard wrote else { throw NaviDesktopError.couldNotWrite }

        var attemptedSend = false
        var matchedDraft = false
        var enabledSend = false
        for _ in 0..<15 {
            try await Task.sleep(for: .milliseconds(100))
            guard let current = try? self.chat(pid) else { continue }
            let visible = transcript(in: current)
            guard anchor?.matches(visible) ?? visible.turns.isEmpty else { throw NaviDesktopError.switched }
            let matchesDraft = normalized(draft(in: current.input)) == normalized(prompt)
            matchedDraft = matchedDraft || matchesDraft
            guard current.stop == nil, let send = current.send, enabled(send) else { continue }
            enabledSend = true
            guard matchesDraft else { continue }
            attemptedSend = true
            guard await foregroundChecked("send", pid: pid, operation: { self.press(send) }) else {
                throw NaviDesktopError.notConfirmed
            }
            break
        }
        guard attemptedSend else {
            logger.notice("Navi composer did not enable delivery; draft matched=\(matchedDraft) send enabled=\(enabledSend)")
            throw NaviDesktopError.couldNotWrite
        }

        // Once the button has been pressed, any uncertainty is reported instead of sending a second time.
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(150))
            if let current = try? self.chat(pid), expected.matches(transcript(in: current)) { return expected }
        }
        throw NaviDesktopError.notConfirmed
    }

    func snapshot(for anchor: Anchor) async throws -> NaviDesktopTranscript {
        let snapshot = try transcript(in: chat(await naviPID()))
        guard anchor.matches(snapshot) else { throw NaviDesktopError.switched }
        return snapshot
    }

    func stop(_ anchor: Anchor) async throws {
        let pid = try await naviPID()
        let current = try chat(pid)
        guard anchor.matches(transcript(in: current)) else { throw NaviDesktopError.switched }
        guard let control = current.stop else { return }
        guard await foregroundChecked("stop", pid: pid, operation: { self.press(control) }) else {
            throw NaviDesktopError.noChat
        }
    }

    private func naviPID() async throws -> pid_t {
        guard AXIsProcessTrusted() else { throw NaviDesktopError.permission }
        guard let pid = await MainActor.run(body: {
            NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier).first?.processIdentifier
        }) else { throw NaviDesktopError.notRunning }
        return pid
    }

    private func chat(_ pid: pid_t) throws -> Chat {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.8)
        let windows = value(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
        for window in windows + [application] {
            guard let web = find(in: window, limit: 160, where: { self.role($0) == "AXWebArea" }) else { continue }
            if let chat = composer(in: web) { return chat }
        }
        logger.notice("Navi chat controls unavailable; AX window count=\(windows.count)")
        throw NaviDesktopError.noChat
    }

    private func composer(in web: AXUIElement) -> Chat? {
        var queue = [web]
        var offset = 0
        while offset < queue.count && offset < 700 {
            let region = queue[offset]
            let controls = children(region)
            offset += 1
            queue.append(contentsOf: controls)
            let send = controls.first { button($0, "发送") }
            let stop = controls.first { role($0) == "AXButton" && NaviDesktopTranscript.isStopLabel(label($0)) }
            guard send != nil || stop != nil else { continue }

            let directInput = controls.first { role($0) == "AXTextArea" }
            let input = directInput ?? find(in: region, limit: 55, where: {
                self.role($0) == "AXTextArea" && NaviDesktopTranscript.isComposerHint(self.placeholder(in: $0))
            })
            guard let input else { continue }
            return Chat(interface: web, region: region, input: input, send: send, stop: stop)
        }
        return nil
    }

    private func transcript(in chat: Chat) -> NaviDesktopTranscript {
        var remaining = 1800
        let nodes = children(chat.region).compactMap { makeNode($0, depth: 0, remaining: &remaining) }
        return .parse(nodes)
    }

    private func makeNode(_ element: AXUIElement, depth: Int, remaining: inout Int) -> NaviDesktopNode? {
        guard remaining > 0 else { return nil }
        remaining -= 1
        let elementRole = role(element)
        let leaf = elementRole == "AXButton" || elementRole == "AXTextArea" || elementRole == "AXStaticText"
        let text = elementRole == "AXButton" ? label(element) : string(element, kAXValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute)
        let nodes = leaf || depth >= 9 ? [] : children(element).compactMap {
            makeNode($0, depth: depth + 1, remaining: &remaining)
        }
        return .init(role: elementRole, text: text, children: nodes)
    }

    private func draft(in element: AXUIElement) -> String {
        let value = string(element, kAXValueAttribute)
        if !value.isEmpty { return value }
        let hint = placeholder(in: element)
        return children(element).lazy.map { self.string($0, kAXValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute) }
            .filter { $0 != hint && !NaviDesktopTranscript.isComposerHint($0) }.joined()
    }

    private func placeholder(in input: AXUIElement) -> String {
        string(input, "AXPlaceholderValue")
    }

    private func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func isForeground(_ pid: pid_t) async -> Bool {
        await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    }

    private func foregroundChecked<T>(_ action: String, pid: pid_t, operation: () throws -> T) async rethrows -> T {
        let before = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        let result = try operation()
        let after = await MainActor.run { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        logger.notice("\(action, privacy: .public): Navi foreground before=\(before == pid) after=\(after == pid)")
        return result
    }

    private func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    private func enabled(_ element: AXUIElement) -> Bool {
        value(element, kAXEnabledAttribute) as? Bool == true
    }

    private func role(_ element: AXUIElement) -> String { string(element, kAXRoleAttribute) }

    private func label(_ element: AXUIElement) -> String {
        string(element, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute)
    }

    private func button(_ element: AXUIElement, _ title: String) -> Bool {
        role(element) == "AXButton" && label(element) == title
    }

    private func string(_ element: AXUIElement, _ attributes: String...) -> String {
        for attribute in attributes {
            if let text = value(element, attribute) as? String, !text.isEmpty { return text }
        }
        return ""
    }

    private func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    private func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private func find(in root: AXUIElement, limit: Int, where predicate: (AXUIElement) -> Bool) -> AXUIElement? {
        var queue = [root]
        var offset = 0
        while offset < queue.count && offset < limit {
            let item = queue[offset]
            if predicate(item) { return item }
            offset += 1
            queue.append(contentsOf: children(item))
        }
        return nil
    }
}
