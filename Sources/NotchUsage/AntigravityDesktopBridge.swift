import AppKit
import ApplicationServices
import Foundation
import NotchUsageCore

private enum AntigravityDesktopError: Error {
    case notInstalled, notRunning, permission, unsupportedPanel, switched
}

actor AntigravityDesktopBridge {
    private static let bundleIdentifier = "com.google.antigravity"

    private struct Panel {
        let transcript: AXUIElement
        let sessionID: String
        let isGenerating: Bool
    }

    func snapshot(for sessionID: String) async throws -> AntigravityChatSnapshot {
        try snapshot(for: sessionID, pid: await processID())
    }

    private func snapshot(for sessionID: String, pid: pid_t) throws -> AntigravityChatSnapshot {
        let current = try panel(for: pid)
        guard current.sessionID == sessionID else { throw AntigravityDesktopError.switched }
        let result = try snapshot(of: current)
        let latest = try panel(for: pid)
        guard latest.sessionID == sessionID, CFEqual(latest.transcript, current.transcript),
              latest.isGenerating == result.isGenerating else { throw AntigravityDesktopError.switched }
        return result
    }

    func open(_ anchor: AntigravityChatAnchor) async throws {
        let pid = try await processID()
        guard anchor.matches(try snapshot(for: anchor.sessionID, pid: pid)) else { throw AntigravityDesktopError.switched }
        let activated = await MainActor.run {
            NSRunningApplication(processIdentifier: pid)?.activate(options: []) == true
        }
        guard activated else { throw AntigravityDesktopError.notRunning }
        guard anchor.matches(try snapshot(for: anchor.sessionID, pid: pid)) else { throw AntigravityDesktopError.switched }
    }

    @MainActor
    private func processID() throws -> pid_t {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier) != nil else {
            throw AntigravityDesktopError.notInstalled
        }
        guard AXIsProcessTrusted() else { throw AntigravityDesktopError.permission }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier)
        guard running.count == 1, let pid = running.first?.processIdentifier else {
            throw AntigravityDesktopError.notRunning
        }
        return pid
    }

    private func panel(for pid: pid_t) throws -> Panel {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.8)
        guard let rawWindow = value(application, kAXFocusedWindowAttribute),
              CFGetTypeID(rawWindow) == AXUIElementGetTypeID() else { throw AntigravityDesktopError.unsupportedPanel }
        let window = unsafeDowncast(rawWindow, to: AXUIElement.self)
        let panels = try descendants(of: window, limit: 850, matching: {
            self.matches($0, roles: ["AXGroup", "AXLandmark", "AXRegion", "AXSplitGroup", "AXWebArea"],
                         labels: ["agent", "agent chat", "agent panel", "antigravity agent", "智能体", "智能体对话"])
        })
        guard panels.count == 1, let root = panels.first else { throw AntigravityDesktopError.unsupportedPanel }
        let controls = try descendants(of: root, limit: 450, matching: {
            self.role($0) == "AXButton" || self.isTranscript($0)
        })
        guard let transcript = unique(controls, where: isTranscript),
              let id = AntigravityChatAnchor.desktopSessionID(
                transcriptIdentifier: value(transcript, kAXIdentifierAttribute) as? String,
                panelIdentifier: value(root, kAXIdentifierAttribute) as? String
              ) else {
            throw AntigravityDesktopError.unsupportedPanel
        }
        let isGenerating = controls.contains { matches($0, roles: ["AXButton"],
            labels: ["stop generating", "stop generation", "stop response", "cancel generation", "停止生成", "停止回复"]) }
        return Panel(transcript: transcript, sessionID: id, isGenerating: isGenerating)
    }

    private func snapshot(of panel: Panel) throws -> AntigravityChatSnapshot {
        let messageRoles: Set<String> = ["AXGroup", "AXArticle", "AXListItem", "AXHeading"]
        let userLabels: Set<String> = ["user message", "your message", "you", "用户消息", "你"]
        let replyLabels: Set<String> = ["assistant response", "agent response", "antigravity response",
                                        "assistant message", "助手回复", "智能体回复"]
        let messageLabels = userLabels.union(replyLabels)
        let messages = try descendants(of: panel.transcript, limit: 1600, matching: {
            self.matches($0, roles: messageRoles, labels: messageLabels)
        })
        if messages.isEmpty {
            let content = try descendants(of: panel.transcript, limit: 1600, matching: {
                self.role($0) == "AXStaticText" && !self.text(of: $0).isEmpty
            })
            guard content.isEmpty else { throw AntigravityDesktopError.unsupportedPanel }
        }

        var turns: [AntigravityChatSnapshot.Turn] = []
        for message in messages {
            let parts = try descendants(of: message, limit: 800, matching: {
                ["AXStaticText", "AXTextArea"].contains(self.role($0))
            })
            let content = parts.map(text(of:)).filter { !$0.isEmpty }.joined(separator: "\n")
            if matches(message, roles: messageRoles, labels: userLabels) {
                guard !content.isEmpty else { throw AntigravityDesktopError.unsupportedPanel }
                turns.append(.init(prompt: content, reply: ""))
            } else if let last = turns.indices.last {
                if !content.isEmpty {
                    if !turns[last].reply.isEmpty { turns[last].reply += "\n" }
                    turns[last].reply += content
                }
            } else {
                throw AntigravityDesktopError.unsupportedPanel
            }
        }
        return .init(sessionID: panel.sessionID, turns: turns, isGenerating: panel.isGenerating)
    }

    private func isTranscript(_ element: AXUIElement) -> Bool {
        matches(element, roles: ["AXGroup", "AXList", "AXScrollArea", "AXLog"],
                labels: ["chat messages", "conversation messages", "conversation transcript", "对话消息", "聊天记录"])
    }

    private func matches(_ element: AXUIElement, roles: Set<String>, labels: Set<String>) -> Bool {
        guard roles.contains(role(element)) else { return false }
        return [kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue"].contains { attribute in
            guard let label = value(element, attribute) as? String else { return false }
            return labels.contains(label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
    }

    private func unique(_ elements: [AXUIElement], where matches: (AXUIElement) -> Bool) -> AXUIElement? {
        let candidates = elements.filter(matches)
        return candidates.count == 1 ? candidates.first : nil
    }

    private func descendants(of root: AXUIElement, limit: Int,
                             matching matches: (AXUIElement) -> Bool) throws -> [AXUIElement] {
        var stack = Array(try children(of: root).reversed())
        var result: [AXUIElement] = []
        var visited = 0
        while let element = stack.popLast() {
            visited += 1
            guard visited <= limit else { throw AntigravityDesktopError.unsupportedPanel }
            if matches(element) {
                result.append(element)
            } else {
                stack.append(contentsOf: try children(of: element).reversed())
            }
        }
        return result
    }

    private func children(of element: AXUIElement) throws -> [AXUIElement] {
        var result: CFTypeRef?
        switch AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &result) {
        case .success:
            guard let children = result as? [AXUIElement] else { throw AntigravityDesktopError.unsupportedPanel }
            return children
        case .attributeUnsupported, .noValue:
            return []
        default:
            throw AntigravityDesktopError.unsupportedPanel
        }
    }

    private func role(_ element: AXUIElement) -> String {
        value(element, kAXRoleAttribute) as? String ?? ""
    }

    private func text(of element: AXUIElement) -> String {
        value(element, kAXValueAttribute) as? String ?? value(element, kAXTitleAttribute) as? String ?? ""
    }

    private func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }
}
