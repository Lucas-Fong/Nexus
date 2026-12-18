import AppKit
import Carbon
import ApplicationServices
import Foundation
import NotchUsageCore
import OSLog

enum NaviDesktopError: LocalizedError {
    case permission, notRunning, noChat, busy, existingDraft, switched, couldNotStart, couldNotWrite, backgroundFocusChanged, notConfirmed

    case conversationUpdated, attachmentPermission, attachmentRejected(String)

    var errorDescription: String? {
        switch self {
        case .permission: "请在 Nexus 的「应用权限」里申请辅助功能"
        case .notRunning: "请打开 Navi 并登录，再回到 Nexus"
        case .noChat: "Navi 的聊天控件暂不可用。请检查 Navi 是否已登录并显示主窗口"
        case .busy: "Navi 正在处理另一轮。请等它完成，再回到 Nexus 发送"
        case .existingDraft: "Navi 里有未发送的草稿，请先处理后再发送"
        case .switched: "未能匹配原 Navi 会话。请打开原会话后刷新回复"
        case .conversationUpdated: "Navi 会话有新消息，请刷新回复后再试"
        case .couldNotStart: "Navi 未能创建新对话"
        case .couldNotWrite: "Navi 未接受后台输入，消息已保留在 Nexus"
        case .backgroundFocusChanged: "Navi 请求切换到前台，消息已保留在 Nexus"
        case .attachmentPermission: "Navi 需要辅助功能权限来选择附件。请在 Nexus 的应用权限中检查授权"
        case .attachmentRejected(let name): "Navi 未确认添加“\(name)”。请检查文件类型、大小和 Navi 的当前草稿"
        case .notConfirmed: "Navi 未确认发送。请先查看 Navi 的会话记录"
        }
    }
}

/// Text turns use targeted accessibility actions. Selecting files uses Navi’s native file picker.
actor NaviDesktopBridge {
    static let bundleIdentifier = "ai.entverse.navi"
    private let logger = Logger(subsystem: NexusEdition.current.bundleIdentifier, category: "NaviChat")

    typealias Anchor = NaviDesktopTranscript.Anchor

    private struct Chat {
        let application: AXUIElement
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

    func send(_ prompt: String, attachments: [URL], after anchor: Anchor?) async throws -> Anchor {
        let pid = try await naviPID()
        let previous = attachments.isEmpty ? nil : await MainActor.run { NSWorkspace.shared.frontmostApplication }
        defer { if let previous { Self.restoreFocus(previous, from: pid) } }
        var chat = try await foregroundChecked("locate", pid: pid) { try self.chat(pid) }
        guard chat.stop == nil else { throw NaviDesktopError.busy }
        guard openFileSheet(chat.application) == nil, normalized(draft(in: chat.input)).isEmpty,
              attachmentControls(in: chat).isEmpty else { throw NaviDesktopError.existingDraft }
        for file in attachments where !CodexChatAttachments.isReadableFile(file) {
            throw NaviDesktopError.attachmentRejected(file.lastPathComponent)
        }
        if !attachments.isEmpty, !CGPreflightPostEventAccess() { throw NaviDesktopError.attachmentPermission }
        if let anchor {
            try checkCurrentTurns(anchor, in: transcript(in: chat))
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

        if !attachments.isEmpty {
            try await Self.activateNavi(pid)
            try await Task.sleep(for: .milliseconds(150))
            chat = try await attach(attachments, in: chat, pid: pid, after: anchor)
        }

        let expected = anchor?.appending(prompt: prompt) ?? Anchor(prompt: prompt)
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
            try checkCurrentTurns(anchor, in: visible)
            let matchesDraft = normalized(draft(in: current.input)) == normalized(prompt)
            matchedDraft = matchedDraft || matchesDraft
            guard current.stop == nil, let send = current.send, enabled(send) else { continue }
            let attached = attachmentControls(in: current).map { label($0) }.sorted()
            guard attached == attachments.map({ "移除 " + $0.lastPathComponent }).sorted() else {
                throw NaviDesktopError.notConfirmed
            }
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
            if let current = try? self.chat(pid),
               expected.matches(transcript(in: current), allowingFollowUps: true) { return expected }
        }
        throw NaviDesktopError.notConfirmed
    }

    private func attach(_ files: [URL], in initial: Chat, pid: pid_t, after anchor: Anchor?) async throws -> Chat {
        var chat = initial
        var addedNames: [String] = []
        var chooser: AXUIElement?
        do {
            for file in files {
                try checkCurrentTurns(anchor, in: transcript(in: chat))
                guard normalized(draft(in: chat.input)).isEmpty else { throw NaviDesktopError.existingDraft }
                guard chat.stop == nil else { throw NaviDesktopError.busy }
                let expectedName = "移除 " + file.lastPathComponent
                guard openFileSheet(chat.application) == nil,
                      let control = find(in: chat.region, limit: 300, where: { self.button($0, "添加资料") }),
                      press(control)
                else { throw NaviDesktopError.attachmentRejected(file.lastPathComponent) }

                chooser = try await waitForUI { self.openFileSheet(chat.application) }
                guard let sheet = chooser, await postKey(kVK_ANSI_G, flags: [.maskCommand, .maskShift], pid: pid)
                else { throw NaviDesktopError.attachmentRejected(file.lastPathComponent) }

                let path = try await waitForUI {
                    self.find(in: sheet, limit: 80) {
                        self.string($0, kAXIdentifierAttribute) == "PathTextField"
                    }
                }
                guard let path, value(path, kAXFocusedAttribute) as? Bool == true,
                      AXUIElementSetAttributeValue(path, kAXValueAttribute as CFString, file.path as CFString) == .success
                else { throw NaviDesktopError.attachmentRejected(file.lastPathComponent) }
                try await Task.sleep(for: .milliseconds(150))
                guard value(path, kAXFocusedAttribute) as? Bool == true, await postKey(kVK_Return, pid: pid)
                else { throw NaviDesktopError.attachmentRejected(file.lastPathComponent) }

                let open = try await waitForUI {
                    guard self.selectedFile(in: sheet, matches: file) else { return nil as AXUIElement? }
                    return self.find(in: sheet, limit: 200) {
                        self.string($0, kAXIdentifierAttribute) == "OKButton" && self.enabled($0)
                    }
                }
                guard let open, press(open)
                else { throw NaviDesktopError.attachmentRejected(file.lastPathComponent) }

                addedNames.append(expectedName)
                let expected = addedNames.sorted()
                let refreshed = try await waitForUI {
                    guard let current = try? self.chat(pid),
                          anchor?.matches(self.transcript(in: current)) ?? self.transcript(in: current).turns.isEmpty,
                          self.attachmentControls(in: current).map({ self.label($0) }).sorted() == expected
                    else { return nil as Chat? }
                    return current
                }
                guard let refreshed else { throw NaviDesktopError.attachmentRejected(file.lastPathComponent) }
                chat = refreshed
                chooser = nil
            }
            return chat
        } catch {
            if let chooser, let cancel = find(in: chooser, limit: 200, where: {
                self.string($0, kAXIdentifierAttribute) == "CancelButton"
            }) { _ = press(cancel) }
            if let current = try? self.chat(pid),
               anchor?.matches(transcript(in: current)) ?? transcript(in: current).turns.isEmpty,
               normalized(draft(in: current.input)).isEmpty {
                var remaining = addedNames
                for control in attachmentControls(in: current) {
                    if let index = remaining.firstIndex(of: label(control)) {
                        _ = press(control)
                        remaining.remove(at: index)
                    }
                }
            }
            throw error
        }
    }

    private func openFileSheet(_ app: AXUIElement) -> AXUIElement? {
        let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        return windows.lazy.flatMap { self.children($0) }.first {
            self.string($0, kAXIdentifierAttribute) == "open-panel"
        }
    }

    private func attachmentControls(in chat: Chat) -> [AXUIElement] {
        elements(in: chat.region, limit: 400).filter {
            role($0) == "AXButton" && label($0).hasPrefix("移除 ")
        }
    }

    private func selectedFile(in sheet: AXUIElement, matches file: URL) -> Bool {
        let nodes = elements(in: sheet, limit: 100)
        guard !nodes.contains(where: { string($0, kAXIdentifierAttribute) == "GoToWindow" }) else { return false }
        let expected = file.resolvingSymlinksInPath().standardizedFileURL.path
        for node in nodes {
            for attribute in [kAXSelectedChildrenAttribute, kAXSelectedRowsAttribute] {
                guard let selected = value(node, attribute) as? [AXUIElement], selected.count == 1,
                      let item = selected.first else { continue }
                if elements(in: item, limit: 16).contains(where: {
                    (value($0, kAXURLAttribute) as? URL)?.resolvingSymlinksInPath().standardizedFileURL.path == expected
                }) { return true }
            }
        }
        return false
    }

    private func waitForUI<T>(_ inspect: () -> T?) async throws -> T? {
        for _ in 0..<25 {
            if let result = inspect() { return result }
            try await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private nonisolated static func restoreFocus(_ previous: NSRunningApplication, from pid: pid_t) {
        Task { @MainActor in
            if previous.processIdentifier != pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                previous.activate(options: [])
            }
        }
    }

    @MainActor
    private static func activateNavi(_ pid: pid_t) async throws {
        guard let navi = NSRunningApplication(processIdentifier: pid), let url = navi.bundleURL else {
            throw NaviDesktopError.notRunning
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    private func postKey(_ key: Int, flags: CGEventFlags = [], pid: pid_t) async -> Bool {
        await MainActor.run {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: false)
            else { return false }
            down.flags = flags
            up.flags = flags
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            return true
        }
    }

    func snapshot(for anchor: Anchor) async throws -> NaviDesktopTranscript {
        let snapshot = try transcript(in: chat(await naviPID()))
        guard anchor.matches(snapshot, allowingFollowUps: true) else { throw NaviDesktopError.switched }
        return snapshot
    }

    private func checkCurrentTurns(_ anchor: Anchor?, in snapshot: NaviDesktopTranscript) throws {
        guard anchor?.matches(snapshot, allowingFollowUps: true) ?? snapshot.turns.isEmpty else {
            throw NaviDesktopError.switched
        }
        if let anchor, anchor.count < snapshot.turns.count { throw NaviDesktopError.conversationUpdated }
    }

    func stop(_ anchor: Anchor) async throws {
        let pid = try await naviPID()
        let current = try chat(pid)
        try checkCurrentTurns(anchor, in: transcript(in: current))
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
            if let chat = composer(in: web, application: application) { return chat }
        }
        logger.notice("Navi chat controls unavailable; AX window count=\(windows.count)")
        throw NaviDesktopError.noChat
    }

    private func composer(in web: AXUIElement, application: AXUIElement) -> Chat? {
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
            return Chat(application: application, interface: web, region: region, input: input, send: send, stop: stop)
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

    private func elements(in root: AXUIElement, limit: Int) -> [AXUIElement] {
        var queue = [root]
        var index = 0
        while index < queue.count && index < limit {
            queue.append(contentsOf: children(queue[index]))
            index += 1
        }
        return Array(queue.prefix(limit))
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
