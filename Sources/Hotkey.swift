import Cocoa
import QuartzCore

enum TriggerBehavior: String, CaseIterable {
    case singleTap
    case doubleTap
    case holdToTalk

    var title: String {
        switch self {
        case .singleTap:  return "Single tap"
        case .doubleTap:  return "Double tap"
        case .holdToTalk: return "Hold to talk"
        }
    }
}

/// The global trigger. Bare modifier taps are used deliberately: a modifier
/// pressed on its own means nothing to macOS or to any app, so a double-tap can
/// never shadow a shortcut in whatever you are typing into — including Grok
/// Build's own Ctrl+Space.
enum Trigger: String, CaseIterable {
    case rightCommand
    case rightOption
    case control
    case fnGlobe
    case f5

    var title: String {
        switch self {
        case .rightCommand: return "Right ⌘"
        case .rightOption:  return "Right ⌥"
        case .control:      return "Control ⌃"
        case .fnGlobe:      return "🌐 (fn)"
        case .f5:           return "F5"
        }
    }

    func gesture(behavior: TriggerBehavior) -> String {
        switch behavior {
        case .singleTap:
            return self == .f5 ? "Press F5" : "Tap " + title
        case .doubleTap:
            return self == .f5 ? "Double-press F5" : "Double-tap " + title
        case .holdToTalk:
            return "Hold \(title) to talk"
        }
    }

    /// One phrase for several keys, e.g. "Hold 🌐 (fn) or Right ⌘ to talk".
    static func gesture(for triggers: [Trigger], behavior: TriggerBehavior) -> String {
        guard triggers.count > 1 else { return (triggers.first ?? .rightCommand).gesture(behavior: behavior) }
        let keys = triggers.map(\.title).joined(separator: " or ")
        switch behavior {
        case .singleTap:  return "Tap " + keys
        case .doubleTap:  return "Double-tap " + keys
        case .holdToTalk: return "Hold \(keys) to talk"
        }
    }

    var shortTitle: String {
        switch self {
        case .rightCommand: return "⌘⌘"
        case .rightOption:  return "⌥⌥"
        case .control:      return "⌃"
        case .fnGlobe:      return "🌐"
        case .f5:           return "F5"
        }
    }

    /// Accepted keyCodes + the flag that means "this key is down".
    /// Control matches BOTH controls: MacBook keyboards have no right Control at
    /// all, so a right-only match would simply never fire on this machine.
    var modifier: (keyCodes: Set<Int64>, flag: CGEventFlags)? {
        switch self {
        case .rightCommand: return ([54], .maskCommand)
        case .rightOption:  return ([61], .maskAlternate)
        case .control:      return ([59, 62], .maskControl)
        case .fnGlobe:      return ([63], .maskSecondaryFn)
        case .f5:           return nil
        }
    }
}

/// Watches the whole system for the trigger, and for the click that ends a
/// recording.
///
/// This is an ACTIVE tap that returns events untouched, not a listen-only one.
/// Behaviourally identical, but the permission differs: listen-only taps require
/// Input Monitoring, active taps run on the Accessibility grant. Listen-only made
/// macOS prompt for a permission that does not even appear in the Accessibility
/// list, and until it was granted the tap silently received nothing.
final class DoubleTapRightCommand {

    private let window: CFTimeInterval = 0.42
    private static let f5KeyCode: Int64 = 96
    private static let modifierKeyCodes: Set<Int64> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    private var tap: CFMachPort?
    private var loggedFirstEvent = false

    /// Every enabled trigger key. Each keeps its own gesture state and the
    /// callbacks say which key acted, so keys can carry different settings.
    var triggers: Set<Trigger> = [.rightCommand] {
        didSet { if triggers != oldValue { resetGestureState(cancelActiveHold: true) } }
    }
    /// Single-key convenience, kept for callers that only use one trigger.
    var trigger: Trigger {
        get { triggers.first ?? .rightCommand }
        set { triggers = [newValue] }
    }
    var behavior: TriggerBehavior = .doubleTap {
        didSet { resetGestureState(cancelActiveHold: true) }
    }

    /// A tap only counts when the key goes down and back up with no other input.
    /// A hold waits briefly before starting, so ordinary shortcuts such as ⌃C do
    /// not flash the recorder while the second key is being pressed.
    private let tapMaxHold: CFTimeInterval = 0.35
    private let holdDelay: CFTimeInterval = 0.18

    private final class GestureState {
        var lastTapAt: CFTimeInterval = 0
        var sawKeyDownSinceTap = false
        var pressedAt: CFTimeInterval = 0
        var activityAtPress: UInt64 = 0
        var triggerIsDown = false
        var holdActivated = false
        var holdInvalidated = false
        var holdStartWorkItem: DispatchWorkItem?
        var f5IsDown = false
    }
    private var states: [Trigger: GestureState] = [:]

    private func state(_ trigger: Trigger) -> GestureState {
        if let existing = states[trigger] { return existing }
        let created = GestureState()
        states[trigger] = created
        return created
    }

    /// Total input activity the system has seen. Sampling this at press and at
    /// release tells us whether ANYTHING was done while the modifier was held —
    /// i.e. whether this was a chord — WITHOUT needing to observe the events
    /// themselves. Unlike reading key events, these counters are not
    /// permission-gated, which is what lets single-tap work without Input
    /// Monitoring.
    ///
    /// Clicks and scrolls are counted too: ⌃-click is the right-click gesture and
    /// ⌃-scroll is screen zoom. Neither moves a key counter, and both would
    /// otherwise look exactly like a bare tap.
    private static let watchedActivity: [CGEventType] = [
        .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
    ]
    static var activityCounterOverride: (() -> UInt64)?

    /// Keystrokes H2T posts itself — its paste — move the same counters as
    /// the user's. They are noted here so a trigger pressed while H2T pastes
    /// is not mistaken for a shortcut and ignored.
    private static var syntheticKeyDowns: [CFTimeInterval] = []

    static func noteSyntheticKeyDown() {
        let now = CACurrentMediaTime()
        syntheticKeyDowns = syntheticKeyDowns.filter { now - $0 < 5 } + [now]
    }

    /// Has the user done anything since the trigger went down? A keystroke
    /// H2T posted a moment ago may not have reached the counter yet, so
    /// movement up to the number it posted is taken as its own.
    private static func userActivity(since pressedAt: CFTimeInterval, from start: UInt64) -> Bool {
        let moved = activityCounter() &- start
        let own = UInt64(syntheticKeyDowns.filter { $0 >= pressedAt - 0.05 }.count)
        return moved > own
    }

    private static func activityCounter() -> UInt64 {
        if let activityCounterOverride { return activityCounterOverride() }
        var total: UInt64 = 0
        for type in watchedActivity {
            total &+= UInt64(CGEventSource.counterForEventType(.combinedSessionState, eventType: type))
            total &+= UInt64(CGEventSource.counterForEventType(.hidSystemState, eventType: type))
        }
        return total
    }
    /// Off unless H2T_DEBUG_KEYS is set — this would otherwise leave a keystroke
    /// trail on disk, which a dictation tool has no business doing.
    private let debugKeys = ProcessInfo.processInfo.environment["H2T_DEBUG_KEYS"] != nil
        || UserDefaults.standard.bool(forKey: "debugKeys")
    var onTrigger: (Trigger) -> Void = { _ in }
    var onHoldStart: (Trigger) -> Void = { _ in }
    var onHoldEnd: (Trigger) -> Void = { _ in }
    var onHoldCancel: (Trigger) -> Void = { _ in }
    var onFirstEvent: () -> Void = {}

    /// A click anywhere on screen, in CoreGraphics global coordinates. Only
    /// delivered while `watchClicks` is set — that is what lets a recording stop
    /// itself the moment you click where the text should go.
    var onClickAnywhere: (CGPoint) -> Void = { _ in }
    var watchClicks = false

    /// Escape pressed during a recording — the user wants this thrown away.
    var onCancel: () -> Void = {}

    /// The mouse button (zero-based, never left or right) that opens the refine
    /// pop-up. Its presses are swallowed: the button belongs to H2T.
    var refineMouseButton: Int?
    var onRefineButton: () -> Void = {}
    /// Set when H2T took a press. A release is taken only to match one:
    /// a press that reached apps (say, the click that recorded this button)
    /// must get its release too, or apps treat the button as held forever —
    /// and Chromium apps then ignore ordinary left clicks on menus.
    private var swallowedRefinePress = false

    private static let escapeKeyCode: Int64 = 53
    private var cancelTimer: Timer?
    private var escapeWasDown = false

    /// Escape is watched two ways, because either can be unavailable.
    ///
    /// The event tap only receives key presses when Input Monitoring has been
    /// granted, which H2T deliberately does not require. `CGEventSource.keyState`
    /// asks the hardware whether a key is down and is not gated behind that
    /// permission, so polling it covers the common case. Whichever notices first
    /// wins; a flag stops the cancel firing twice.
    func watchForCancel(_ on: Bool) {
        cancelTimer?.invalidate()
        cancelTimer = nil
        escapeWasDown = false
        guard on else { return }

        cancelTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
            guard let self else { return }
            let down = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(Self.escapeKeyCode))
            if down, !self.escapeWasDown {
                self.escapeWasDown = true
                DispatchQueue.main.async { self.onCancel() }
            } else if !down {
                self.escapeWasDown = false
            }
        }
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }

        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
                 | CGEventMask(1 << CGEventType.keyDown.rawValue)
                 | CGEventMask(1 << CGEventType.keyUp.rawValue)
                 | CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
                 | CGEventMask(1 << CGEventType.otherMouseDown.rawValue)
                 | CGEventMask(1 << CGEventType.otherMouseUp.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                var swallow = false
                if let refcon {
                    swallow = Unmanaged<DoubleTapRightCommand>.fromOpaque(refcon)
                        .takeUnretainedValue()
                        .handle(type, event)
                }
                return swallow ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else { return false }

        tap = port
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func stop() {
        resetGestureState(cancelActiveHold: true)
        loggedFirstEvent = false
        guard let port = tap else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        CFMachPortInvalidate(port)
        tap = nil
    }

    /// Returns true to swallow the event.
    func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if !loggedFirstEvent {
            loggedFirstEvent = true
            DispatchQueue.main.async { [weak self] in self?.onFirstEvent() }
        }

        // macOS disables a tap that is slow or gets interrupted; re-arm it.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = tap { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }

        if type == .otherMouseDown || type == .otherMouseUp {
            let button = event.getIntegerValueField(.mouseEventButtonNumber)
            if type == .otherMouseUp {
                guard swallowedRefinePress, refineMouseButton.map(Int64.init) == button else { return false }
                swallowedRefinePress = false
                return true
            }
            guard let refineMouseButton, button == Int64(refineMouseButton) else { return false }
            swallowedRefinePress = true
            DispatchQueue.main.async { [weak self] in self?.onRefineButton() }
            return true
        }

        if type == .leftMouseDown {
            guard watchClicks else { return false }
            let location = event.location
            DispatchQueue.main.async { [weak self] in self?.onClickAnywhere(location) }
            return false
        }

        if type == .keyDown || type == .keyUp {
            let code = event.getIntegerValueField(.keyboardEventKeycode)

            if triggers.contains(.f5), code == Self.f5KeyCode {
                return handleF5(type: type, event: event)
            }

            guard type == .keyDown else { return false }

            // Only meaningful when Input Monitoring happens to be granted; the
            // keyState poll above covers everyone else.
            if code == Self.escapeKeyCode, cancelTimer != nil, !escapeWasDown {
                escapeWasDown = true
                DispatchQueue.main.async { [weak self] in self?.onCancel() }
                return false
            }
            // A real keystroke means the modifier press was part of a shortcut
            // (⌘C, ⌥→ …), not a bare tap. Invalidate.
            if debugKeys { Log.write("    [keys] keyDown code=\(code) → invalidating tap") }
            for trigger in triggers {
                let gesture = state(trigger)
                if behavior == .holdToTalk, gesture.triggerIsDown { invalidateHold(trigger) }
                gesture.sawKeyDownSinceTap = true
                gesture.lastTapAt = 0
            }
            return false
        }

        guard type == .flagsChanged else { return false }

        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let matched = triggers.first { $0.modifier?.keyCodes.contains(code) == true }

        // Any other modifier joining in — including another trigger key — makes
        // this a chord for every trigger that is down, not a tap or a hold.
        if Self.modifierKeyCodes.contains(code), !event.flags.isEmpty {
            for trigger in triggers where trigger != matched {
                let gesture = state(trigger)
                if behavior == .holdToTalk, gesture.triggerIsDown { invalidateHold(trigger) }
                gesture.lastTapAt = 0
                gesture.pressedAt = 0
            }
        }
        guard let trigger = matched, let spec = trigger.modifier else { return false }
        let gesture = state(trigger)

        let now = CACurrentMediaTime()
        let isDown = event.flags.contains(spec.flag)

        if debugKeys {
            Log.write("    [keys] trigger-mod \(isDown ? "DOWN" : "UP") code=\(code) sawKeyDown=\(gesture.sawKeyDownSinceTap) held=\(String(format: "%.2f", now - gesture.pressedAt))")
        }

        if isDown {
            switch behavior {
            case .singleTap:
                gesture.pressedAt = now
                gesture.activityAtPress = Self.activityCounter()
                gesture.sawKeyDownSinceTap = false
            case .doubleTap:
                if now - gesture.lastTapAt < window && !gesture.sawKeyDownSinceTap {
                    gesture.lastTapAt = 0
                    gesture.sawKeyDownSinceTap = false
                    DispatchQueue.main.async { [weak self] in self?.onTrigger(trigger) }
                } else {
                    gesture.lastTapAt = now
                    gesture.sawKeyDownSinceTap = false
                }
            case .holdToTalk:
                beginHold(trigger, at: now)
                gesture.sawKeyDownSinceTap = false
            }
            return false
        }

        if behavior == .holdToTalk {
            endHold(trigger)
            return false
        }

        // Release. A single tap only counts if NOTHING was struck while the key was
        // held, and it was held briefly — a chord or a long hold is not a tap.
        let activityNow = Self.activityCounter()
        let didSomethingElse = Self.userActivity(since: gesture.pressedAt, from: gesture.activityAtPress)

        if debugKeys {
            Log.write("    [keys] release: usedAsChord=\(didSomethingElse) "
                + "activity \(gesture.activityAtPress)→\(activityNow) held=\(String(format: "%.2f", now - gesture.pressedAt))")
        }

        if behavior == .singleTap, gesture.pressedAt > 0, !gesture.sawKeyDownSinceTap,
           !didSomethingElse, now - gesture.pressedAt < tapMaxHold {
            gesture.pressedAt = 0
            DispatchQueue.main.async { [weak self] in self?.onTrigger(trigger) }
        }
        return false
    }

    /// F5 is a regular key rather than a modifier, so both down and up are
    /// swallowed to keep the system Dictation shortcut from firing too.
    private func handleF5(type: CGEventType, event: CGEvent) -> Bool {
        let gesture = state(.f5)
        if type == .keyUp {
            guard gesture.f5IsDown else { return false }
            gesture.f5IsDown = false
            if behavior == .holdToTalk { endHold(.f5) }
            return true
        }

        let bareKey = event.flags
            .intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
            .isEmpty
        guard bareKey else { return false }
        guard type == .keyDown, !gesture.f5IsDown else { return true }
        gesture.f5IsDown = true
        let now = CACurrentMediaTime()
        switch behavior {
        case .singleTap:
            DispatchQueue.main.async { [weak self] in self?.onTrigger(.f5) }
        case .doubleTap:
            if now - gesture.lastTapAt < window {
                gesture.lastTapAt = 0
                DispatchQueue.main.async { [weak self] in self?.onTrigger(.f5) }
            } else {
                gesture.lastTapAt = now
            }
        case .holdToTalk:
            beginHold(.f5, at: now)
        }
        return true
    }

    private func beginHold(_ trigger: Trigger, at now: CFTimeInterval) {
        let gesture = state(trigger)
        guard !gesture.triggerIsDown else { return }
        gesture.holdStartWorkItem?.cancel()
        gesture.triggerIsDown = true
        gesture.holdActivated = false
        gesture.holdInvalidated = false
        gesture.pressedAt = now
        gesture.activityAtPress = Self.activityCounter()

        let startingActivity = gesture.activityAtPress
        let work = DispatchWorkItem { [weak self] in
            guard let self, gesture.triggerIsDown, !gesture.holdInvalidated else { return }
            guard !Self.userActivity(since: now, from: startingActivity) else {
                self.invalidateHold(trigger)
                return
            }
            gesture.holdActivated = true
            self.onHoldStart(trigger)
        }
        gesture.holdStartWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + holdDelay, execute: work)
    }

    private func endHold(_ trigger: Trigger) {
        let gesture = state(trigger)
        gesture.holdStartWorkItem?.cancel()
        gesture.holdStartWorkItem = nil
        let shouldFinish = gesture.holdActivated && !gesture.holdInvalidated
        gesture.triggerIsDown = false
        gesture.holdActivated = false
        gesture.holdInvalidated = false
        gesture.pressedAt = 0
        if shouldFinish { DispatchQueue.main.async { [weak self] in self?.onHoldEnd(trigger) } }
    }

    private func invalidateHold(_ trigger: Trigger) {
        let gesture = state(trigger)
        gesture.holdStartWorkItem?.cancel()
        gesture.holdStartWorkItem = nil
        guard !gesture.holdInvalidated else { return }
        gesture.holdInvalidated = true
        if gesture.holdActivated {
            gesture.holdActivated = false
            DispatchQueue.main.async { [weak self] in self?.onHoldCancel(trigger) }
        }
    }

    private func resetGestureState(cancelActiveHold: Bool) {
        for (trigger, gesture) in states {
            gesture.holdStartWorkItem?.cancel()
            if cancelActiveHold, gesture.holdActivated {
                DispatchQueue.main.async { [weak self] in self?.onHoldCancel(trigger) }
            }
        }
        states = [:]
    }
}
