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
