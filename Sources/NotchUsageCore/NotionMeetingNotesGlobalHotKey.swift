import Carbon.HIToolbox
import Foundation

public struct NotionMeetingNotesShortcut: Codable, Equatable, Sendable {
    public static let `default` = NotionMeetingNotesShortcut(
        keyCode: UInt32(kVK_F1),
        modifiers: UInt32(controlKey)
    )
    public static let noteDefault = NotionMeetingNotesShortcut(
        keyCode: UInt32(kVK_ANSI_N),
        modifiers: UInt32(controlKey | optionKey)
    )

    public static let quickCaptureDefault = NotionMeetingNotesShortcut(
        keyCode: UInt32(kVK_ANSI_N),
        modifiers: UInt32(controlKey | optionKey | shiftKey)
    )
    public static let quickCaptureSaveDefault = NotionMeetingNotesShortcut(
        keyCode: UInt32(kVK_Return),
        modifiers: UInt32(cmdKey)
    )

    private static let allowedModifiers = UInt32(cmdKey | optionKey | controlKey | shiftKey)
    private static let modifierKeyCodes: Set<UInt32> = [
        UInt32(kVK_Command),
        UInt32(kVK_RightCommand),
        UInt32(kVK_Shift),
        UInt32(kVK_RightShift),
        UInt32(kVK_Option),
        UInt32(kVK_RightOption),
        UInt32(kVK_Control),
        UInt32(kVK_RightControl)
    ]

    public let keyCode: UInt32
    public let modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers & Self.allowedModifiers
    }

    public var isValid: Bool {
        keyCode <= 127 &&
            !Self.modifierKeyCodes.contains(keyCode) &&
            modifiers != 0
    }

    public func matchesKeyPress(keyCode: UInt32, modifiers: UInt32) -> Bool {
        guard isValid, self.modifiers == modifiers else { return false }
        let returnKeys = [UInt32(kVK_Return), UInt32(kVK_ANSI_KeypadEnter)]
        return self.keyCode == keyCode || (returnKeys.contains(self.keyCode) && returnKeys.contains(keyCode))
    }

    public var displayName: String {
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("Control") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("Option") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("Shift") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("Command") }
        parts.append(Self.keyName(for: keyCode))
        return parts.joined(separator: " + ")
    }

    /// Compact macOS-style notation for narrow action buttons, such as `⌃⌥N`.
    public var compactDisplayName: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + Self.compactKeyName(for: keyCode)
    }

    /// AppKit's menu-key representation for this hardware key. The Carbon registration below
    /// remains the actual global shortcut; this only mirrors the current shortcut in the menu.
    public var menuKeyEquivalent: String? {
        let functionKeys: [UInt32] = [
            UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4), UInt32(kVK_F5),
            UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8), UInt32(kVK_F9), UInt32(kVK_F10),
            UInt32(kVK_F11), UInt32(kVK_F12), UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15),
            UInt32(kVK_F16), UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19), UInt32(kVK_F20)
        ]
        if let index = functionKeys.firstIndex(of: keyCode) {
            return String(UnicodeScalar(0xF704 + UInt32(index))!)
        }

        let equivalents: [UInt32: String] = [
            UInt32(kVK_ANSI_A): "a", UInt32(kVK_ANSI_B): "b", UInt32(kVK_ANSI_C): "c",
            UInt32(kVK_ANSI_D): "d", UInt32(kVK_ANSI_E): "e", UInt32(kVK_ANSI_F): "f",
            UInt32(kVK_ANSI_G): "g", UInt32(kVK_ANSI_H): "h", UInt32(kVK_ANSI_I): "i",
            UInt32(kVK_ANSI_J): "j", UInt32(kVK_ANSI_K): "k", UInt32(kVK_ANSI_L): "l",
            UInt32(kVK_ANSI_M): "m", UInt32(kVK_ANSI_N): "n", UInt32(kVK_ANSI_O): "o",
            UInt32(kVK_ANSI_P): "p", UInt32(kVK_ANSI_Q): "q", UInt32(kVK_ANSI_R): "r",
            UInt32(kVK_ANSI_S): "s", UInt32(kVK_ANSI_T): "t", UInt32(kVK_ANSI_U): "u",
            UInt32(kVK_ANSI_V): "v", UInt32(kVK_ANSI_W): "w", UInt32(kVK_ANSI_X): "x",
            UInt32(kVK_ANSI_Y): "y", UInt32(kVK_ANSI_Z): "z",
            UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2",
            UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5",
            UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_8): "8",
            UInt32(kVK_ANSI_9): "9", UInt32(kVK_Return): "\r", UInt32(kVK_Tab): "\t",
            UInt32(kVK_Space): " ", UInt32(kVK_Escape): "\u{1B}",
            UInt32(kVK_Delete): "\u{8}", UInt32(kVK_ForwardDelete): "\u{F728}",
            UInt32(kVK_LeftArrow): "\u{F702}", UInt32(kVK_RightArrow): "\u{F703}",
            UInt32(kVK_UpArrow): "\u{F700}", UInt32(kVK_DownArrow): "\u{F701}"
        ]
        return equivalents[keyCode]
    }

    public var includesControl: Bool { modifiers & UInt32(controlKey) != 0 }
    public var includesOption: Bool { modifiers & UInt32(optionKey) != 0 }
    public var includesShift: Bool { modifiers & UInt32(shiftKey) != 0 }
    public var includesCommand: Bool { modifiers & UInt32(cmdKey) != 0 }

    private static func keyName(for keyCode: UInt32) -> String {
        let functionKeys: [UInt32] = [
            UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4), UInt32(kVK_F5),
            UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8), UInt32(kVK_F9), UInt32(kVK_F10),
            UInt32(kVK_F11), UInt32(kVK_F12), UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15),
            UInt32(kVK_F16), UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19), UInt32(kVK_F20)
        ]
        if let index = functionKeys.firstIndex(of: keyCode) {
            return "F\(index + 1)"
        }

        let names: [UInt32: String] = [
            UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C",
            UInt32(kVK_ANSI_D): "D", UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F",
            UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H", UInt32(kVK_ANSI_I): "I",
            UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
            UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O",
            UInt32(kVK_ANSI_P): "P", UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R",
            UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T", UInt32(kVK_ANSI_U): "U",
            UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
            UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
            UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2",
            UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5",
            UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_8): "8",
            UInt32(kVK_ANSI_9): "9", UInt32(kVK_Return): "Return", UInt32(kVK_ANSI_KeypadEnter): "Enter", UInt32(kVK_Tab): "Tab",
            UInt32(kVK_Space): "Space", UInt32(kVK_Escape): "Escape", UInt32(kVK_Delete): "Delete",
            UInt32(kVK_ForwardDelete): "Forward Delete", UInt32(kVK_LeftArrow): "←",
            UInt32(kVK_RightArrow): "→", UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓"
        ]
        return names[keyCode] ?? "键码 \(keyCode)"
    }

    private static func compactKeyName(for keyCode: UInt32) -> String {
        let compactNames: [UInt32: String] = [
            UInt32(kVK_Return): "↩", UInt32(kVK_ANSI_KeypadEnter): "⌤", UInt32(kVK_Tab): "⇥", UInt32(kVK_Space): "␣",
            UInt32(kVK_Escape): "⎋", UInt32(kVK_Delete): "⌫", UInt32(kVK_ForwardDelete): "⌦",
            UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
            UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓"
        ]
        if let compactName = compactNames[keyCode] {
            return compactName
        }
        return keyName(for: keyCode)
    }
}

public protocol NotionMeetingNotesGlobalHotKeyRegistration: AnyObject {
    func unregister()
}

public protocol NotionMeetingNotesGlobalHotKeyRegistering: AnyObject {
    func register(
        keyCode: UInt32,
        modifiers: UInt32,
        onPressed: @escaping () -> Void
    ) -> (any NotionMeetingNotesGlobalHotKeyRegistration)?
}

@MainActor
public final class NotionMeetingNotesGlobalHotKey {
    public static let defaultKeyCode = NotionMeetingNotesShortcut.default.keyCode
    public static let defaultModifiers = NotionMeetingNotesShortcut.default.modifiers

    private let registrar: any NotionMeetingNotesGlobalHotKeyRegistering
    private var registration: (any NotionMeetingNotesGlobalHotKeyRegistration)?

    public init(registrar: any NotionMeetingNotesGlobalHotKeyRegistering = CarbonNotionMeetingNotesGlobalHotKeyRegistrar()) {
        self.registrar = registrar
    }

    /// A second registration needs a distinct Carbon identifier so a note shortcut cannot
    /// trigger the meeting-record handler (or vice versa).
    public convenience init(identifier: UInt32) {
        self.init(registrar: CarbonNotionMeetingNotesGlobalHotKeyRegistrar(identifier: identifier))
    }

    @discardableResult
    public func start(
        shortcut: NotionMeetingNotesShortcut,
        onPressed: @escaping () -> Void
    ) -> Bool {
        stop()
        guard shortcut.isValid else { return false }
        registration = registrar.register(
            keyCode: shortcut.keyCode,
            modifiers: shortcut.modifiers,
            onPressed: onPressed
        )
        return registration != nil
    }

    @discardableResult
    public func start(onPressed: @escaping () -> Void) -> Bool {
        start(shortcut: .default, onPressed: onPressed)
    }

    public func stop() {
        registration?.unregister()
        registration = nil
    }
}

public final class CarbonNotionMeetingNotesGlobalHotKeyRegistrar: NotionMeetingNotesGlobalHotKeyRegistering {
    private let identifier: UInt32

    public init(identifier: UInt32 = 1) {
        self.identifier = identifier
    }

    public func register(
        keyCode: UInt32,
        modifiers: UInt32,
        onPressed: @escaping () -> Void
    ) -> (any NotionMeetingNotesGlobalHotKeyRegistration)? {
        let registration = CarbonNotionMeetingNotesGlobalHotKeyRegistration(
            identifier: identifier,
            onPressed: onPressed
        )
        return registration.install(keyCode: keyCode, modifiers: modifiers) ? registration : nil
    }
}

private final class CarbonNotionMeetingNotesGlobalHotKeyRegistration: NotionMeetingNotesGlobalHotKeyRegistration {
    private var eventHandler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private let identifier: UInt32
    private let onPressed: () -> Void

    init(identifier: UInt32, onPressed: @escaping () -> Void) {
        self.identifier = identifier
        self.onPressed = onPressed
    }

    deinit {
        unregister()
    }

    func install(keyCode: UInt32, modifiers: UInt32) -> Bool {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            notionMeetingNotesHotKeyHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        guard handlerStatus == noErr else { return false }

        let identifier = EventHotKeyID(signature: OSType(0x4E584D4E), id: identifier) // NXMN
        let registrationStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            identifier,
            GetApplicationEventTarget(),
            0,
            &hotKey
        )
        guard registrationStatus == noErr else {
            unregister()
            return false
        }
        return true
    }

    func unregister() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }

    func pressed(event: EventRef?) -> Bool {
        guard let event else { return false }
        var receivedIdentifier = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &receivedIdentifier
        )
        guard status == noErr,
              receivedIdentifier.signature == OSType(0x4E584D4E),
              receivedIdentifier.id == identifier else {
            return false
        }
        onPressed()
        return true
    }
}

private func notionMeetingNotesHotKeyHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    return Unmanaged<CarbonNotionMeetingNotesGlobalHotKeyRegistration>
        .fromOpaque(userData)
        .takeUnretainedValue()
        .pressed(event: event) == true ? noErr : OSStatus(eventNotHandledErr)
}
