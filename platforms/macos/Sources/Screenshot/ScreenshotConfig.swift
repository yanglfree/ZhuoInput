import AppKit
import Carbon.HIToolbox

/// What happens right after a screenshot is confirmed.
public enum ScreenshotAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case copyToClipboard = "copy_to_clipboard"
    case saveToFile = "save_to_file"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .copyToClipboard: return "复制到剪贴板"
        case .saveToFile: return "保存为 PNG 文件"
        }
    }
}

/// A global screenshot shortcut expressed with Carbon virtual key codes and modifiers.
///
/// Virtual key codes are layout independent physical keys, which is exactly what
/// `RegisterEventHotKey` consumes. Persisting the raw key code keeps the shortcut stable
/// across input-source switches (a requirement for a global hotkey owned by an IME).
public struct ScreenshotShortcut: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    /// ⌃⌥A — deliberately avoids ⌘⇧A, which WeChat (and a few editors) already own.
    public static let `default` = ScreenshotShortcut(
        keyCode: UInt32(kVK_ANSI_A),
        carbonModifiers: UInt32(controlKey | optionKey)
    )

    public static let modifierMask: UInt32 = UInt32(cmdKey | shiftKey | optionKey | controlKey)

    public init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        guard !Self.isModifierKeyCode(Int(event.keyCode)) else { return nil }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }

        // A global hotkey must combine at least two modifiers: a single ⌘/⌃/⌥ chord
        // (⌘C, ⌘V, ⌘Q…) would otherwise be hijacked system-wide.
        guard Self.modifierCount(mods) >= 2 else { return nil }

        self.init(keyCode: UInt32(event.keyCode), carbonModifiers: mods)
    }

    public var modifierCount: Int {
        Self.modifierCount(carbonModifiers)
    }

    /// Reserved system chords that must never be turned into a global hotkey.
    public var isReserved: Bool {
        Self.reservedShortcuts.contains(self)
    }

    public var isValid: Bool {
        !keyName.isEmpty && modifierCount >= 2 && !isReserved
    }

    public var hasStrongModifier: Bool {
        (carbonModifiers & UInt32(cmdKey | optionKey | controlKey)) != 0
    }

    private static func modifierCount(_ modifiers: UInt32) -> Int {
        var count = 0
        if modifiers & UInt32(cmdKey) != 0 { count += 1 }
        if modifiers & UInt32(shiftKey) != 0 { count += 1 }
        if modifiers & UInt32(optionKey) != 0 { count += 1 }
        if modifiers & UInt32(controlKey) != 0 { count += 1 }
        return count
    }

    private static let reservedShortcuts: [ScreenshotShortcut] = [
        ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_Q), carbonModifiers: UInt32(cmdKey | shiftKey)),   // 注销
        ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_Q), carbonModifiers: UInt32(cmdKey | controlKey)), // 锁屏
        ScreenshotShortcut(keyCode: UInt32(kVK_Escape), carbonModifiers: UInt32(cmdKey | optionKey)),  // 强制退出
        ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_3), carbonModifiers: UInt32(cmdKey | shiftKey)),
        ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_4), carbonModifiers: UInt32(cmdKey | shiftKey)),
        ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_5), carbonModifiers: UInt32(cmdKey | shiftKey)),
    ]

    /// Apple's canonical modifier order: ⌃⌥⇧⌘.
    public var modifierSymbols: String {
        var symbols = ""
        if carbonModifiers & UInt32(controlKey) != 0 { symbols += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { symbols += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { symbols += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { symbols += "⌘" }
        return symbols
    }

    public var displayString: String {
        modifierSymbols + keyName
    }

    public var keyName: String {
        Self.keyNames[Int(keyCode)] ?? "Key\(keyCode)"
    }

    /// Safe fallbacks used only when the *default* shortcut cannot be registered
    /// (for example because another utility already owns it).
    public static func fallbackCandidates(excluding shortcut: ScreenshotShortcut) -> [ScreenshotShortcut] {
        let candidates: [ScreenshotShortcut] = [
            .default,
            ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: UInt32(controlKey | optionKey)),
            ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_X), carbonModifiers: UInt32(controlKey | optionKey)),
            ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(controlKey | shiftKey)),
            ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_X), carbonModifiers: UInt32(cmdKey | shiftKey)),
            ScreenshotShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(cmdKey | shiftKey)),
        ]
        return candidates.filter { $0 != shortcut }
    }

    private static func isModifierKeyCode(_ keyCode: Int) -> Bool {
        let modifierKeyCodes: Set<Int> = [
            kVK_Command, kVK_Shift, kVK_CapsLock, kVK_Option, kVK_Control,
            kVK_RightCommand, kVK_RightShift, kVK_RightOption, kVK_RightControl,
            kVK_Function,
        ]
        return modifierKeyCodes.contains(keyCode)
    }

    private static let keyNames: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
        kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
        kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[",
        kVK_ANSI_RightBracket: "]", kVK_ANSI_Backslash: "\\", kVK_ANSI_Semicolon: ";",
        kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
        kVK_ANSI_Slash: "/", kVK_ANSI_Grave: "`",
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]
}
