import Carbon.HIToolbox
import Foundation
import NotchUsageCore

@MainActor
enum NotionMeetingNotesGlobalHotKeyTests {
    static func run() {
        TestCase.run("Notion 会议纪要快捷键：默认使用 Control F1") {
            TestCase.expectEqual(
                NotionMeetingNotesShortcut.default.keyCode,
                UInt32(kVK_F1)
            )
            TestCase.expectEqual(
                NotionMeetingNotesShortcut.default.modifiers,
                UInt32(controlKey)
            )
        }

        TestCase.run("Notion 笔记快捷键：默认使用 Control Option N") {
            TestCase.expectEqual(
                NotionMeetingNotesShortcut.noteDefault.keyCode,
                UInt32(kVK_ANSI_N)
            )
            TestCase.expectEqual(
                NotionMeetingNotesShortcut.noteDefault.modifiers,
                UInt32(controlKey | optionKey)
            )
        }

        TestCase.run("Notion 快捷键编辑：点击笔记输入框只修改笔记快捷键") {
            var shortcuts = NotionQuickActionShortcuts(
                meetingRecord: .default,
                note: .noteDefault
            )
            let replacement = NotionMeetingNotesShortcut(
                keyCode: UInt32(kVK_ANSI_B),
                modifiers: UInt32(controlKey | optionKey)
            )

            shortcuts.update(replacement, for: .note)

            TestCase.expectEqual(shortcuts.meetingRecord, .default)
            TestCase.expectEqual(shortcuts.note, replacement)
        }

        TestCase.run("Notion 会议纪要快捷键：菜单显示当前全局组合") {
            TestCase.expectEqual(
                NotionMeetingNotesShortcut.default.menuKeyEquivalent,
                String(UnicodeScalar(0xF704)!)
            )

            let custom = NotionMeetingNotesShortcut(
                keyCode: UInt32(kVK_ANSI_K),
                modifiers: UInt32(controlKey | optionKey)
            )
            TestCase.expectEqual(custom.menuKeyEquivalent, "k")
        }

        TestCase.run("Notion 快捷键：卡片使用紧凑符号展示") {
            TestCase.expectEqual(NotionMeetingNotesShortcut.default.compactDisplayName, "⌃F1")
            let custom = NotionMeetingNotesShortcut(
                keyCode: UInt32(kVK_ANSI_2),
                modifiers: UInt32(controlKey | optionKey)
            )
            TestCase.expectEqual(custom.compactDisplayName, "⌃⌥2")
        }

        TestCase.run("Notion 快捷操作：卡片以 Notion 分区和精简文案呈现") {
            TestCase.expectEqual(NotionQuickActionShortcutTarget.sectionTitle, "Notion")
            TestCase.expectEqual(NotionQuickActionShortcutTarget.meetingRecord.cardActionTitle, "会议纪要")
            TestCase.expectEqual(NotionQuickActionShortcutTarget.note.cardActionTitle, "新建笔记")
        }

        TestCase.run("Notion 会议纪要快捷键：注册后触发一次并在停止时释放") {
            let registrar = RecordingMeetingNotesHotKeyRegistrar(shouldRegister: true)
            let hotKey = NotionMeetingNotesGlobalHotKey(registrar: registrar)
            var pressedCount = 0

            TestCase.expectEqual(hotKey.start(shortcut: .default) { pressedCount += 1 }, true)
            registrar.trigger()
            TestCase.expectEqual(pressedCount, 1)

            hotKey.stop()
            TestCase.expectEqual(registrar.unregisterCount, 1)
        }

        TestCase.run("Notion 会议纪要快捷键：注册冲突不阻塞菜单入口") {
            let registrar = RecordingMeetingNotesHotKeyRegistrar(shouldRegister: false)
            let hotKey = NotionMeetingNotesGlobalHotKey(registrar: registrar)
            var pressedCount = 0

            TestCase.expectEqual(hotKey.start(shortcut: .default) { pressedCount += 1 }, false)
            registrar.trigger()
            hotKey.stop()

            TestCase.expectEqual(pressedCount, 0)
            TestCase.expectEqual(registrar.unregisterCount, 0)
        }

        TestCase.run("Notion 会议纪要快捷键：修改时先释放旧组合再注册新组合") {
            let registrar = RecordingMeetingNotesHotKeyRegistrar(shouldRegister: true)
            let hotKey = NotionMeetingNotesGlobalHotKey(registrar: registrar)
            let replacement = NotionMeetingNotesShortcut(
                keyCode: UInt32(kVK_ANSI_K),
                modifiers: UInt32(controlKey | optionKey)
            )

            TestCase.expectEqual(hotKey.start(shortcut: .default) {}, true)
            TestCase.expectEqual(hotKey.start(shortcut: replacement) {}, true)

            TestCase.expectEqual(registrar.unregisterCount, 1)
            TestCase.expectEqual(registrar.registeredKeyCodes, [UInt32(kVK_F1), UInt32(kVK_ANSI_K)])
            TestCase.expectEqual(registrar.registeredModifiers, [UInt32(controlKey), UInt32(controlKey | optionKey)])
        }

        TestCase.run("Notion 会议纪要：未配置、创建或打开失败会回到配置，而非声称已开始录音") {
            TestCase.expectEqual(NotionMeetingNotesLaunchResult.notConfigured.requiresConfiguration, true)
            TestCase.expectEqual(NotionMeetingNotesLaunchResult.invalidConfiguration.requiresConfiguration, true)
            TestCase.expectEqual(NotionMeetingNotesLaunchResult.creationFailed.requiresConfiguration, true)
            TestCase.expectEqual(NotionMeetingNotesLaunchResult.openFailed.requiresConfiguration, true)
            TestCase.expectEqual(NotionMeetingNotesLaunchResult.opened.requiresConfiguration, false)
        }
    }
}

private final class RecordingMeetingNotesHotKeyRegistrar: NotionMeetingNotesGlobalHotKeyRegistering {
    private let shouldRegister: Bool
    private var handler: (() -> Void)?
    private(set) var unregisterCount = 0
    private(set) var registeredKeyCodes: [UInt32] = []
    private(set) var registeredModifiers: [UInt32] = []

    init(shouldRegister: Bool) {
        self.shouldRegister = shouldRegister
    }

    func register(
        keyCode: UInt32,
        modifiers: UInt32,
        onPressed: @escaping () -> Void
    ) -> (any NotionMeetingNotesGlobalHotKeyRegistration)? {
        registeredKeyCodes.append(keyCode)
        registeredModifiers.append(modifiers)
        guard shouldRegister else { return nil }
        handler = onPressed
        return RecordingMeetingNotesHotKeyRegistration { [weak self] in
            self?.unregisterCount += 1
            self?.handler = nil
        }
    }

    func trigger() {
        handler?()
    }
}

private final class RecordingMeetingNotesHotKeyRegistration: NotionMeetingNotesGlobalHotKeyRegistration {
    private let onUnregister: () -> Void
    private var isActive = true

    init(onUnregister: @escaping () -> Void) {
        self.onUnregister = onUnregister
    }

    func unregister() {
        guard isActive else { return }
        isActive = false
        onUnregister()
    }
}
