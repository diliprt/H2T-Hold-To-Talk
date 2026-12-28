import Foundation

/// A keyboard shortcut as Carbon registers it, with the name shown in menus.
struct KeyCombo: Equatable {
    struct Modifiers: OptionSet, Equatable {
        let rawValue: Int
        static let control = Modifiers(rawValue: 1)
        static let option  = Modifiers(rawValue: 2)
        static let shift   = Modifiers(rawValue: 4)
        static let command = Modifiers(rawValue: 8)

        /// In the order macOS menus print them.
        var symbols: String {
            (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
                + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
        }

        /// Carbon's cmdKey, shiftKey, optionKey and controlKey bits.
        var carbonFlags: UInt32 {
            (contains(.command) ? 0x0100 : 0) | (contains(.shift) ? 0x0200 : 0)
                | (contains(.option) ? 0x0800 : 0) | (contains(.control) ? 0x1000 : 0)
        }
    }

    let keyCode: UInt32
    let modifiers: Modifiers
    /// "R", "F13", "Space" — captured when recorded, since a key code alone
    /// doesn't say what the key is called on this keyboard layout.
    let keyName: String

    var display: String { modifiers.symbols + keyName }

    static let refineDefault = KeyCombo(keyCode: 15, modifiers: [.control, .option], keyName: "R")
    static let pasteLast = KeyCombo(keyCode: 9, modifiers: [.control, .option], keyName: "V")

    /// F1–F20. A bare function key types nothing, so it may stand alone.
    static let functionKeys: [UInt32: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    /// Keys whose printed character says nothing useful.
    static let specialKeyNames: [UInt32: String] = [
        49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 117: "⌦", 53: "Esc",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
    ]

    /// Editing and app shortcuts every Mac user relies on; taking one would
    /// break it in every app.
    private static let systemCommandKeys: Set<UInt32> = [
        0, 1, 6, 7, 8, 9, 12, 13, 17, 45, 31, 35, 3, 48, 49, // A S Z X C V Q W T N O P F Tab Space
    ]

    enum Verdict: Equatable {
        case allowed
        case needsModifier
        case reserved(String)

        var message: String? {
            switch self {
            case .allowed:            return nil
            case .needsModifier:      return "Add ⌘, ⌃ or ⌥ — on its own that key would type"
            case .reserved(let why):  return why
            }
        }
    }

    var verdict: Verdict {
        if self == Self.pasteLast { return .reserved("⌃⌥V is H2T's paste-last shortcut") }
        let hasRealModifier = !modifiers.intersection([.command, .control, .option]).isEmpty
        if !hasRealModifier, Self.functionKeys[keyCode] == nil { return .needsModifier }
        if modifiers.subtracting(.shift) == .command, Self.systemCommandKeys.contains(keyCode) {
            return .reserved("\(display) is a standard Mac shortcut")
        }
        return .allowed
    }
}

/// What opens the refine pop-up: a key combo (works on every keyboard) and/or
/// a mouse button other than left and right.
enum RefineShortcut {
    static let keyCodeKey = "refineKeyCode"
    static let keyModifiersKey = "refineKeyModifiers"
    static let keyNameKey = "refineKeyName"
    static let mouseButtonKey = "refineMouseButton"

    /// nil when the keyboard shortcut is turned off. ⌃⌥R until changed.
    static func keyCombo(in defaults: UserDefaults = .standard) -> KeyCombo? {
        guard let name = defaults.string(forKey: keyNameKey) else { return .refineDefault }
        guard !name.isEmpty else { return nil }
        return KeyCombo(keyCode: UInt32(defaults.integer(forKey: keyCodeKey)),
                        modifiers: KeyCombo.Modifiers(rawValue: defaults.integer(forKey: keyModifiersKey)),
                        keyName: name)
    }

    static func setKeyCombo(_ combo: KeyCombo?, in defaults: UserDefaults = .standard) {
        defaults.set(Int(combo?.keyCode ?? 0), forKey: keyCodeKey)
        defaults.set(combo?.modifiers.rawValue ?? 0, forKey: keyModifiersKey)
        defaults.set(combo?.keyName ?? "", forKey: keyNameKey)
    }

    /// Zero-based button number as macOS reports it; nil when off (the default).
    static func mouseButton(in defaults: UserDefaults = .standard) -> Int? {
        guard defaults.object(forKey: mouseButtonKey) != nil else { return nil }
        let button = defaults.integer(forKey: mouseButtonKey)
        return isAllowedMouseButton(button) ? button : nil
    }

    static func setMouseButton(_ button: Int?, in defaults: UserDefaults = .standard) {
        if let button, isAllowedMouseButton(button) {
            defaults.set(button, forKey: mouseButtonKey)
        } else {
            defaults.removeObject(forKey: mouseButtonKey)
        }
    }

    /// Left (0) and right (1) clicks are how everything else on the Mac works.
    static func isAllowedMouseButton(_ button: Int) -> Bool { button >= 2 && button < 32 }

    /// Logitech G HUB and most mice number buttons from 1, macOS from 0.
    static func mouseButtonName(_ button: Int) -> String {
        switch button {
        case 2:  return "Middle button (3)"
        case 3:  return "Back button (4)"
        case 4:  return "Forward button (5)"
        default: return "Button \(button + 1)"
        }
    }
}
