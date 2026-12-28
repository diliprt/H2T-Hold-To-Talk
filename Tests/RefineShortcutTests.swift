import Foundation

@main
struct RefineShortcutTests {
    private static var failures = 0

    static func main() {
        let suite = "H2TRefineShortcutTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        testVerdicts()
        testDisplay()
        testStorage(defaults)
        testMouseButtons(defaults)

        if failures == 0 {
            print("✓ refine shortcut tests passed")
        } else {
            print("✗ \(failures) refine shortcut test(s) failed")
            exit(1)
        }
    }

    private static func combo(_ code: UInt32, _ modifiers: KeyCombo.Modifiers, _ name: String) -> KeyCombo {
        KeyCombo(keyCode: code, modifiers: modifiers, keyName: name)
    }

    private static func testVerdicts() {
        expect(KeyCombo.refineDefault.verdict == .allowed, "⌃⌥R is allowed")
        expect(combo(14, [.command, .shift], "E").verdict == .allowed, "⌘⇧E is allowed")
        expect(combo(105, [], "F13").verdict == .allowed, "a bare F13 is allowed")
        expect(combo(15, [], "R").verdict == .needsModifier, "a bare letter would type, so it's refused")
        expect(combo(15, [.shift], "R").verdict == .needsModifier, "⇧ alone is not enough")
        expect(combo(49, [], "Space").verdict == .needsModifier, "a bare Space is refused")
        if case .reserved = KeyCombo.pasteLast.verdict {} else { expect(false, "⌃⌥V stays paste-last") }
        if case .reserved = combo(8, [.command], "C").verdict {} else { expect(false, "⌘C stays copy") }
        if case .reserved = combo(9, [.command, .shift], "V").verdict {} else { expect(false, "⌘⇧V stays reserved") }
        expect(combo(8, [.command, .option], "C").verdict == .allowed, "⌘⌥C is free to use")
        expect(KeyCombo.Verdict.needsModifier.message != nil && KeyCombo.Verdict.allowed.message == nil,
               "refusals explain themselves")
    }

    private static func testDisplay() {
        expect(KeyCombo.refineDefault.display == "⌃⌥R", "default shows as ⌃⌥R")
        expect(combo(14, [.command, .shift, .control, .option], "E").display == "⌃⌥⇧⌘E", "modifiers print in menu order")
        expect(KeyCombo.refineDefault.modifiers.carbonFlags == 0x1800, "⌃⌥ map to Carbon's control and option bits")
        expect(combo(1, [.command, .shift], "S").modifiers.carbonFlags == 0x0300, "⌘⇧ map to Carbon's cmd and shift bits")
    }

    private static func testStorage(_ defaults: UserDefaults) {
        expect(RefineShortcut.keyCombo(in: defaults) == .refineDefault, "⌃⌥R until changed")
        let custom = combo(105, [], "F13")
        RefineShortcut.setKeyCombo(custom, in: defaults)
        expect(RefineShortcut.keyCombo(in: defaults) == custom, "a recorded combo is kept")
        RefineShortcut.setKeyCombo(nil, in: defaults)
        expect(RefineShortcut.keyCombo(in: defaults) == nil, "the keyboard shortcut can be turned off")
    }

    private static func testMouseButtons(_ defaults: UserDefaults) {
        expect(RefineShortcut.mouseButton(in: defaults) == nil, "no mouse button until one is chosen")
        expect(!RefineShortcut.isAllowedMouseButton(0) && !RefineShortcut.isAllowedMouseButton(1),
               "left and right clicks can't be taken")
        expect(RefineShortcut.isAllowedMouseButton(2) && RefineShortcut.isAllowedMouseButton(3)
               && RefineShortcut.isAllowedMouseButton(4), "middle and side buttons can")
        RefineShortcut.setMouseButton(3, in: defaults)
        expect(RefineShortcut.mouseButton(in: defaults) == 3, "a chosen button is kept")
        RefineShortcut.setMouseButton(1, in: defaults)
        expect(RefineShortcut.mouseButton(in: defaults) == nil, "a right click is never stored")
        expect(RefineShortcut.mouseButtonName(3) == "Back button (4)", "names count from 1, like mouse software")
        expect(RefineShortcut.mouseButtonName(7) == "Button 8", "other buttons are numbered")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if condition() {
            print("✓ \(message)")
        } else {
            failures += 1
            print("✗ \(message)")
        }
    }
}
