import Cocoa
import Foundation

enum Log {
    static func write(_ message: String) {}
}

@main
struct HotkeyTests {
    private static var failures = 0

    static func main() {
        DoubleTapRightCommand.activityCounterOverride = { 0 }
        testGestureLabels()
        testModifierHold()
        testQuickTapDoesNotRecord()
        testShortcutCancelsHold()
        testOwnPasteDoesNotCancelHold()
        testFnGlobeHold()
        testTwoTriggers()
        testF5Hold()
        testRefineMouseButton()

        if failures == 0 {
            print("✓ hotkey tests passed")
        } else {
            print("✗ \(failures) hotkey test(s) failed")
            exit(1)
        }
    }

    private static func testGestureLabels() {
        let holdLabel = Trigger.control.gesture(behavior: .holdToTalk)
        expect(holdLabel.hasPrefix("Hold Control") && holdLabel.hasSuffix("to talk"),
               "hold-to-talk gesture is described (\(holdLabel))")
        expect(Trigger.f5.gesture(behavior: .doubleTap) == "Double-press F5",
               "F5 double-press gesture is described")
    }

    private static func testModifierHold() {
        let hotkey = makeHoldHotkey()
        var starts = 0
        var ends = 0
        hotkey.onHoldStart = { _ in starts += 1 }
        hotkey.onHoldEnd = { _ in ends += 1 }

        _ = hotkey.handle(.flagsChanged, modifierEvent(down: true))
        wait(0.24)
        expect(starts == 1, "holding the modifier starts recording")

        _ = hotkey.handle(.flagsChanged, modifierEvent(down: false))
        wait(0.03)
        expect(ends == 1, "releasing the modifier finishes recording")
    }

    private static func testQuickTapDoesNotRecord() {
        let hotkey = makeHoldHotkey()
        var starts = 0
        hotkey.onHoldStart = { _ in starts += 1 }

        _ = hotkey.handle(.flagsChanged, modifierEvent(down: true))
        _ = hotkey.handle(.flagsChanged, modifierEvent(down: false))
        wait(0.24)
        expect(starts == 0, "a quick tap does not start hold-to-talk")
    }

    private static func testShortcutCancelsHold() {
        let hotkey = makeHoldHotkey()
        var starts = 0
        var ends = 0
        var cancellations = 0
        hotkey.onHoldStart = { _ in starts += 1 }
        hotkey.onHoldEnd = { _ in ends += 1 }
        hotkey.onHoldCancel = { _ in cancellations += 1 }

        _ = hotkey.handle(.flagsChanged, modifierEvent(down: true))
        wait(0.24)
        _ = hotkey.handle(.keyDown, keyEvent(code: 8, down: true, flags: .maskControl))
        wait(0.03)
        _ = hotkey.handle(.flagsChanged, modifierEvent(down: false))
        wait(0.03)

        expect(starts == 1, "hold starts before a late shortcut chord")
        expect(cancellations == 1, "a shortcut chord cancels active hold-to-talk")
        expect(ends == 0, "a cancelled hold does not insert text on release")
    }

    /// H2T may paste the previous dictation's cleaned text while the key is
    /// already held for the next one. That keystroke moves the same counters.
    private static func testOwnPasteDoesNotCancelHold() {
        var counter: UInt64 = 100
        DoubleTapRightCommand.activityCounterOverride = { counter }
        defer { DoubleTapRightCommand.activityCounterOverride = { 0 } }

        let hotkey = makeHoldHotkey()
        var starts = 0
        hotkey.onHoldStart = { _ in starts += 1 }
        _ = hotkey.handle(.flagsChanged, modifierEvent(down: true))
        DoubleTapRightCommand.noteSyntheticKeyDown()
        counter += 1
        wait(0.24)
        expect(starts == 1, "H2T's own paste keystroke does not cancel a held trigger")
        _ = hotkey.handle(.flagsChanged, modifierEvent(down: false))
        wait(0.03)

        let pending = makeHoldHotkey()
        var pendingStarts = 0
        pending.onHoldStart = { _ in pendingStarts += 1 }
        _ = pending.handle(.flagsChanged, modifierEvent(down: true))
        DoubleTapRightCommand.noteSyntheticKeyDown()      // posted, not yet counted
        wait(0.24)
        expect(pendingStarts == 1, "a paste keystroke the counter has not caught up with is harmless")
        _ = pending.handle(.flagsChanged, modifierEvent(down: false))
        wait(0.03)

        let chord = makeHoldHotkey()
        var chordStarts = 0
        chord.onHoldStart = { _ in chordStarts += 1 }
        _ = chord.handle(.flagsChanged, modifierEvent(down: true))
        counter += 2                                       // a real keystroke the tap did not see
        wait(0.24)
        expect(chordStarts == 0, "a real keystroke during the hold still cancels it")
        _ = chord.handle(.flagsChanged, modifierEvent(down: false))
        wait(0.03)

        let both = makeHoldHotkey()
        var bothStarts = 0
        both.onHoldStart = { _ in bothStarts += 1 }
        _ = both.handle(.flagsChanged, modifierEvent(down: true))
        DoubleTapRightCommand.noteSyntheticKeyDown()
        counter += 3                                       // H2T's paste and a real keystroke
        wait(0.24)
        expect(bothStarts == 0, "a real keystroke is not hidden by H2T's paste")
    }

    private static func testF5Hold() {
        let hotkey = DoubleTapRightCommand()
        hotkey.trigger = .f5
        hotkey.behavior = .holdToTalk
        var starts = 0
        var ends = 0
        hotkey.onHoldStart = { _ in starts += 1 }
        hotkey.onHoldEnd = { _ in ends += 1 }

        let downWasSwallowed = hotkey.handle(.keyDown, keyEvent(code: 96, down: true))
        wait(0.24)
        let upWasSwallowed = hotkey.handle(.keyUp, keyEvent(code: 96, down: false))
        wait(0.03)

        expect(starts == 1 && ends == 1, "F5 supports hold-to-talk")
        expect(downWasSwallowed && upWasSwallowed, "F5 events do not also trigger macOS Dictation")
    }

    private static func testFnGlobeHold() {
        let hotkey = DoubleTapRightCommand()
        hotkey.trigger = .fnGlobe
        hotkey.behavior = .holdToTalk
        var starts = 0
        var ends = 0
        hotkey.onHoldStart = { _ in starts += 1 }
        hotkey.onHoldEnd = { _ in ends += 1 }

        let down = keyEvent(code: 63, down: true, flags: .maskSecondaryFn)
        let up = keyEvent(code: 63, down: false)
        _ = hotkey.handle(.flagsChanged, down)
        wait(0.24)
        _ = hotkey.handle(.flagsChanged, up)
        wait(0.03)

        expect(starts == 1 && ends == 1, "fn/Globe supports hold-to-talk")
    }

    private static func testTwoTriggers() {
        let hotkey = DoubleTapRightCommand()
        hotkey.triggers = [.fnGlobe, .rightCommand]
        hotkey.behavior = .holdToTalk
        var started: [Trigger] = []
        var ended: [Trigger] = []
        var cancelled: [Trigger] = []
        hotkey.onHoldStart = { started.append($0) }
        hotkey.onHoldEnd = { ended.append($0) }
        hotkey.onHoldCancel = { cancelled.append($0) }

        let fnDown = keyEvent(code: 63, down: true, flags: .maskSecondaryFn)
        let fnUp = keyEvent(code: 63, down: false)
        let cmdDown = keyEvent(code: 54, down: true, flags: .maskCommand)
        let cmdUp = keyEvent(code: 54, down: false)

        _ = hotkey.handle(.flagsChanged, fnDown); wait(0.24)
        _ = hotkey.handle(.flagsChanged, fnUp); wait(0.03)
        _ = hotkey.handle(.flagsChanged, cmdDown); wait(0.24)
        _ = hotkey.handle(.flagsChanged, cmdUp); wait(0.03)
        expect(started == [.fnGlobe, .rightCommand] && ended == [.fnGlobe, .rightCommand],
               "each enabled key starts and finishes its own dictation")

        started = []; ended = []
        _ = hotkey.handle(.flagsChanged, fnDown); wait(0.24)
        let both = keyEvent(code: 54, down: true, flags: [.maskSecondaryFn, .maskCommand])
        _ = hotkey.handle(.flagsChanged, both); wait(0.03)
        _ = hotkey.handle(.flagsChanged, keyEvent(code: 63, down: false, flags: .maskCommand)); wait(0.03)
        expect(cancelled == [.fnGlobe] && ended.isEmpty,
               "pressing the other trigger during a hold cancels it as a chord")
    }

    private static func makeHoldHotkey() -> DoubleTapRightCommand {
        let hotkey = DoubleTapRightCommand()
        hotkey.trigger = .control
        hotkey.behavior = .holdToTalk
        return hotkey
    }

    private static func testRefineMouseButton() {
        let hotkey = DoubleTapRightCommand()
        var opened = 0
        hotkey.onRefineButton = { opened += 1 }
        func middle(_ type: CGEventType) -> CGEvent {
            let event = CGEvent(mouseEventSource: nil, mouseType: type,
                                mouseCursorPosition: .zero, mouseButton: .center)!
            event.setIntegerValueField(.mouseEventButtonNumber, value: 2)
            return event
        }

        // Recording: the press reaches apps, then the button is chosen
        // before it is released. The release must reach apps too.
        expect(!hotkey.handle(.otherMouseDown, middle(.otherMouseDown)), "an unclaimed press passes through")
        hotkey.refineMouseButton = 2
        expect(!hotkey.handle(.otherMouseUp, middle(.otherMouseUp)),
               "its release passes through even though the button is now H2T's")

        expect(hotkey.handle(.otherMouseDown, middle(.otherMouseDown)), "a claimed press is taken")
        expect(hotkey.handle(.otherMouseUp, middle(.otherMouseUp)), "and so is its release")
        wait(0.05)
        expect(opened == 1, "one press opens the pop-up once")

        expect(!hotkey.handle(.otherMouseUp, middle(.otherMouseUp)), "a stray release is never taken")
        let back = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: .center)!
        back.setIntegerValueField(.mouseEventButtonNumber, value: 3)
        expect(!hotkey.handle(.otherMouseDown, back), "other buttons pass through")
    }

    private static func modifierEvent(down: Bool) -> CGEvent {
        keyEvent(code: 59, down: down, flags: down ? .maskControl : [])
    }

    private static func keyEvent(code: CGKeyCode,
                                 down: Bool,
                                 flags: CGEventFlags = []) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        event.flags = flags
        return event
    }

    private static func wait(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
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
