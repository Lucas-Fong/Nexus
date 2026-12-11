import AppKit
import ApplicationServices
import Foundation
import NotchUsageCore

/// 通过 macOS 辅助功能 API 操作用户已经登录的 DeepSeek Harness 桌面端。
/// 此桥接层不读取 DSH 的 Cookie、内部令牌或磁盘会话数据库；每一步都对应用户
/// 能在 DSH 中看到的界面动作，因此投递完成后新会话会立即出现在 DSH 会话列表。
@MainActor
final class DSHDesktopAccessibilityBridge: DSHDesktopAutomation {
    private let bundleIdentifier = DSHDesktopAccessibilityLabels.bundleIdentifier
    private let maximumSearchNodes = 1_500
    private let retryCount = 20
    private let retryDelayNanoseconds: UInt64 = 250_000_000

    static func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    static func isDesktopInstalled() -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: DSHDesktopAccessibilityLabels.bundleIdentifier) != nil
    }

    static func requestAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func isAccessibilityTrusted() -> Bool {
        Self.isAccessibilityTrusted()
    }

    func isDesktopRunning() -> Bool {
        runningApplication != nil
    }

    func launchDesktop() -> Bool {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, _ in }
        return true
    }

    func waitForDesktopReady() async -> Bool {
        for _ in 0 ..< retryCount {
            if runningApplication != nil { return true }
            try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
        }
        return false
    }

    func activateDesktop() -> Bool {
        guard let application = runningApplication else { return false }
        return application.activate(options: [.activateIgnoringOtherApps])
    }

    func createNewSession() async -> Bool {
        guard let application = runningApplication else { return false }
        for _ in 0 ..< retryCount {
            let root = AXUIElementCreateApplication(application.processIdentifier)
            if let button = findElement(in: root, role: kAXButtonRole, where: { element in
                DSHDesktopAccessibilityLabels.isNewSession(label(for: element))
            }), AXUIElementPerformAction(button, kAXPressAction as CFString) == .success {
                return true
            }
            try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
        }
        return false
    }

    func setComposerText(_ text: String) async -> Bool {
        guard let application = runningApplication else { return false }
        for _ in 0 ..< retryCount {
            let root = AXUIElementCreateApplication(application.processIdentifier)
            if let composer = findElement(in: root, role: nil, where: { element in
                DSHDesktopAccessibilityLabels.isComposer(label(for: element))
            }) {
                _ = AXUIElementSetAttributeValue(composer, kAXFocusedAttribute as CFString, true as CFTypeRef)
                if AXUIElementSetAttributeValue(composer, kAXValueAttribute as CFString, text as CFTypeRef) == .success {
                    // 让 DSH 的桌面 UI 接收到 value 变化，再查找可用的发送按钮。
                    try? await Task.sleep(nanoseconds: 80_000_000)
                    return true
                }
            }
            try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
        }
        return false
    }

    func isSendEnabled() -> Bool {
        guard let button = sendButton() else { return false }
        return boolAttribute(kAXEnabledAttribute, from: button) ?? false
    }

    func sendMessage() -> Bool {
        guard let button = sendButton() else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    func findAndOpenSession(_ id: String) async -> DSHDesktopSessionSearch {
        guard let runningApplication else { return .unavailable }
        let root = AXUIElementCreateApplication(runningApplication.processIdentifier)
        guard let field = await sessionSearchField(in: root) else { return .unavailable }
        _ = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, true as CFTypeRef)
        if stringAttribute(kAXValueAttribute, from: field) != id,
           AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, id as CFString) != .success {
            return .unavailable
        }

        var sawSearchResults = false
        for _ in 0..<12 {
            if let results = findElement(in: root, role: kAXOutlineRole, where: {
                hasLabel($0, from: ["搜索结果", "Search results"])
            }) {
                sawSearchResults = true
                let rows = childElements(of: results).filter {
                    stringAttribute(kAXRoleAttribute, from: $0) == kAXRowRole
                }
                if rows.count > 1 { return .unavailable }
                if let row = rows.first { return await selectSessionRow(row, in: root) }
            }
            try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
            guard !Task.isCancelled else { return .unavailable }
        }
        return sawSearchResults ? .missing : .unavailable
    }

    func refreshDesktopSessionList() async -> Bool {
        guard let application = runningApplication else { return false }
        let root = AXUIElementCreateApplication(application.processIdentifier)
        guard let composer = findElement(in: root, role: kAXTextAreaRole, where: {
            let label = label(for: $0) + " " + (stringAttribute("AXPlaceholderValue", from: $0) ?? "")
            return DSHDesktopAccessibilityLabels.isComposer(label)
                || label.contains("描述你想要构建的内容") || label.localizedCaseInsensitiveContains("describe what you want")
        }),
        stringAttribute(kAXValueAttribute, from: composer)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false,
        findElement(in: root, role: kAXButtonRole, where: {
            hasLabel($0, from: ["停止生成", "Stop generating"])
        }) == nil else { return false }

        // Request the app's normal quit, which confirms any active background tasks.
        // Keep the window and its confirmation intact if the user needs to decide.
        guard application.terminate() else { return false }
        for _ in 0..<20 {
            if application.isTerminated {
                guard launchDesktop() else { return false }
                return await waitForDesktopReady()
            }
            try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
            guard !Task.isCancelled else { return false }
        }
        return false
    }

    private func sessionSearchField(in root: AXUIElement) async -> AXUIElement? {
        for _ in 0..<48 {
            if let field = findElement(in: root, role: kAXTextFieldRole, where: {
                hasLabel($0, from: ["搜索会话名称", "Search session names"])
            }) {
                return field
            }
            if let button = findElement(in: root, role: kAXButtonRole, where: {
                hasLabel($0, from: ["搜索会话", "Search sessions"])
            }) {
                _ = AXUIElementPerformAction(button, kAXPressAction as CFString)
            }
            try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
            guard !Task.isCancelled else { return nil }
        }
        return nil
    }

    private func selectSessionRow(_ row: AXUIElement, in root: AXUIElement) async -> DSHDesktopSessionSearch {
        if boolAttribute(kAXSelectedAttribute, from: row) == true { return .opened }
        let title = childElements(of: row).compactMap {
            stringAttribute(kAXValueAttribute, from: $0) ?? stringAttribute(kAXTitleAttribute, from: $0)
        }.first ?? label(for: row)
        guard !title.isEmpty, AXUIElementPerformAction(row, kAXPressAction as CFString) == .success else {
            return .unavailable
        }
        for _ in 0..<12 {
            if boolAttribute(kAXSelectedAttribute, from: row) == true { return .opened }
            if findElement(in: root, role: kAXOutlineRole, where: {
                hasLabel($0, from: ["搜索结果", "Search results"])
            }) == nil { return .opened }
            if findElement(in: root, role: kAXRowRole, where: {
                boolAttribute(kAXSelectedAttribute, from: $0) == true && label(for: $0).contains(title)
            }) != nil { return .opened }
            try? await Task.sleep(nanoseconds: retryDelayNanoseconds)
        }
        return .unavailable
    }

    private func hasLabel(_ element: AXUIElement, from labels: [String]) -> Bool {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, "AXPlaceholderValue"].contains { attribute in
            guard let value = stringAttribute(attribute, from: element) else { return false }
            return labels.contains { $0.localizedCaseInsensitiveCompare(value) == .orderedSame }
        }
    }

    private var runningApplication: NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { application in
            application.bundleIdentifier == bundleIdentifier
        }
    }

    private func sendButton() -> AXUIElement? {
        guard let application = runningApplication else { return nil }
        let root = AXUIElementCreateApplication(application.processIdentifier)
        return findElement(in: root, role: kAXButtonRole) { element in
            DSHDesktopAccessibilityLabels.isSend(label(for: element))
        }
    }

    private func findElement(
        in root: AXUIElement,
        role expectedRole: String?,
        where predicate: (AXUIElement) -> Bool
    ) -> AXUIElement? {
        var queue = [root]
        var searched = 0
        while !queue.isEmpty, searched < maximumSearchNodes {
            let element = queue.removeFirst()
            searched += 1
            let matchesRole = expectedRole == nil || stringAttribute(kAXRoleAttribute, from: element) == expectedRole
            if matchesRole, predicate(element) {
                return element
            }
            queue.append(contentsOf: childElements(of: element))
        }
        return nil
    }

    private func label(for element: AXUIElement) -> String {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
            .compactMap { stringAttribute($0, from: element) }
            .joined(separator: " ")
    }

    private func childElements(of element: AXUIElement) -> [AXUIElement] {
        var rawValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &rawValue) == .success,
              let children = rawValue as? [AXUIElement]
        else {
            return []
        }
        return children
    }

    private func stringAttribute(_ attribute: String, from element: AXUIElement) -> String? {
        var rawValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &rawValue) == .success else {
            return nil
        }
        return rawValue as? String
    }

    private func boolAttribute(_ attribute: String, from element: AXUIElement) -> Bool? {
        var rawValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &rawValue) == .success else {
            return nil
        }
        return (rawValue as? NSNumber)?.boolValue
    }
}
