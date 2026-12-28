import Cocoa
import ApplicationServices

/// Puts text into the focused field.
///
/// Primary path is the Accessibility API: read the field's current contents, put
/// the caret at the very end, write the text in. Two things fall out of that —
/// the clipboard is never touched, and the text always lands after what is
/// already there instead of wherever the caret happened to be sitting.
///
/// Some targets (terminals, canvas apps) expose no editable text to Accessibility.
/// Those fall back to a synthetic ⌘V, and the previous clipboard is snapshotted
/// and put back afterwards, so even the fallback leaves no trace.
/// Append-only breadcrumb trail at ~/Library/Logs/H2T.log — the only way to see
/// what happened during a real dictation, since there is no console to watch.
enum Log {
    private static let path = NSHomeDirectory() + "/Library/Logs/H2T.log"
    private static let lock = NSLock()
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS ZZZZZ"
        return f
    }()

    static func write(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "\(formatter.string(from: Date()))  \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: path)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}

enum Inserter {

    enum Method {
        case accessibility
        case clipboard
        case blocked
        case interrupted
    }

    struct Outcome {
        let method: Method
        let app: String?
        /// The text that went in: the dictation, plus a leading space when one
        /// was added to separate it from what the field already held.
        var payload = ""
    }

    // MARK: Permissions

    static var isTrusted: Bool { AXIsProcessTrusted() }

    @discardableResult
    static func requestTrust() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openPrivacyPane(_ anchor: String) {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
        NSWorkspace.shared.open(url)
    }

    static func frontmostAppName() -> String? {
        NSWorkspace.shared.frontmostApplication?.localizedName
    }

    /// Name and icon of the app the text is going to land in.
    static func frontmostApp() -> (name: String?, icon: NSImage?) {
        let app = NSWorkspace.shared.frontmostApplication
        return (app?.localizedName, app?.icon)
    }

    /// Whatever the focused text field currently contains. Used by the self-test
    /// to read back what actually landed.
    static func focusedFieldValue() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system,
                                            kAXFocusedUIElementAttribute as CFString,
                                            &focusedRef) == .success,
              let focusedValue = focusedRef,
              CFGetTypeID(focusedValue) == AXUIElementGetTypeID()
        else { return nil }

        // swiftlint:disable:next force_cast
        let element = focusedValue as! AXUIElement
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success
        else { return nil }
        return valueRef as? String
    }

    /// What the focused element actually looks like — the only way to tell why a
    /// write silently goes nowhere.
    static func describeFocus() -> String {
        guard let element = focusedElement() else { return "focused element: <none>" }

        func attr(_ name: String) -> String {
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &ref) == .success else { return "—" }
            return (ref as? String) ?? "<non-string>"
        }

        var selTextSettable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &selTextSettable)
        var selRangeSettable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &selRangeSettable)

        var valueRef: CFTypeRef?
        let readable = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success
        let valueIsString = (valueRef as? String) != nil

        return """
        role=\(attr(kAXRoleAttribute)) subrole=\(attr(kAXSubroleAttribute)) \
        valueReadable=\(readable) valueIsString=\(valueIsString) \
        selTextSettable=\(selTextSettable.boolValue) selRangeSettable=\(selRangeSettable.boolValue)
        """
    }

    // MARK: Selection capture

    /// What was highlighted when the recording started.
    ///
    /// Captured up front rather than at insertion time, because by then the user
    /// may have clicked elsewhere to choose a destination, which would have
    /// destroyed the selection.
    struct Selection {
        let element: AXUIElement
        let range: CFRange
        let text: String
    }

    /// `pid` reads a specific app's focused field, which it keeps while another
    /// app is in front — as H2T is while it serves a right-click action.
    static func captureSelection(inApp pid: pid_t? = nil) -> Selection? {
        guard isTrusted, let element = pid == nil ? focusedElement() : focusedElement(inApp: pid!)
        else { return nil }

        var textRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &textRef) == .success,
              let selected = textRef as? String,
              !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let value = rangeRef, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }

        var range = CFRange()
        // swiftlint:disable:next force_cast
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }

        Log.write("captured selection: \(range.length) chars")
        return Selection(element: element, range: range, text: selected)
    }

    /// Puts the original selection back so it can be written over. Fails if focus
    /// has moved to a different element since.
    private static func restore(_ selection: Selection) -> Bool {
        guard let current = focusedElement(), CFEqual(current, selection.element) else {
            Log.write("  selection dropped — focus moved to another field")
            return false
        }
        var range = selection.range
        guard let axRange = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(selection.element,
                                            kAXSelectedTextRangeAttribute as CFString,
                                            axRange) == .success
    }

    /// Can the selection be written over in place? Read-only text — a web page,
    /// a PDF — reports a selection too, and a paste there would go nowhere.
    static func canReplace(_ selection: Selection) -> Bool {
        [kAXSelectedTextAttribute, kAXValueAttribute].contains { attribute in
            var settable: DarwinBoolean = false
            return AXUIElementIsAttributeSettable(selection.element, attribute as CFString, &settable) == .success
                && settable.boolValue
        }
    }

    /// Is the same field still focused with the same text at the selection's
    /// range? A right-click action takes seconds; anything typed or moved in
    /// the meantime would otherwise be overwritten.
    static func isIntact(_ selection: Selection) -> Bool {
        guard let current = focusedElement(), CFEqual(current, selection.element) else { return false }

        var range = selection.range
        if let axRange = AXValueCreate(.cfRange, &range) {
            var ref: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(selection.element,
                                                          kAXStringForRangeParameterizedAttribute as CFString,
                                                          axRange, &ref) == .success,
               let text = ref as? String {
                return text == selection.text
            }
        }

        var valueRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(selection.element, kAXValueAttribute as CFString, &valueRef) == .success,
           let value = valueRef as? String {
            let utf16 = value.utf16
            guard selection.range.location >= 0, selection.range.length >= 0,
                  selection.range.location + selection.range.length <= utf16.count else { return false }
            let start = utf16.index(utf16.startIndex, offsetBy: selection.range.location)
            let end = utf16.index(start, offsetBy: selection.range.length)
            return String(utf16[start..<end]) == selection.text
        }
        return false
    }

    /// Like `canReplace`, plus fields that can't be written through
    /// Accessibility but still take a paste: Chrome and Electron text boxes
    /// report their editable ancestor or a text-entry role.
    static func looksEditable(_ selection: Selection) -> Bool {
        if canReplace(selection) { return true }
        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(selection.element, kAXRoleAttribute as CFString, &roleRef)
        let textRoles = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField"] as [String]
        if let role = roleRef as? String, textRoles.contains(role) { return true }
        var ancestor: CFTypeRef?
        return AXUIElementCopyAttributeValue(selection.element, "AXEditableAncestor" as CFString, &ancestor) == .success
            && ancestor != nil
    }

    /// Where the selection is on screen, in Cocoa coordinates (origin bottom
    /// left). Nil when the app won't say, which many do.
    static func selectionBounds(_ selection: Selection) -> NSRect? {
        var range = selection.range
        guard let axRange = AXValueCreate(.cfRange, &range) else { return nil }
        var ref: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(selection.element,
                                                         kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         axRange, &ref) == .success,
              let value = ref, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var rect = CGRect.zero
        // swiftlint:disable:next force_cast
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect), rect.width > 0 || rect.height > 0,
              let primary = NSScreen.screens.first else { return nil }
        return NSRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private static var electronAppsPrepared = Set<pid_t>()

    /// Electron apps (Slack, Teams, VS Code) build their Accessibility tree only
    /// when asked; other apps ignore the attribute. The tree may take a moment,
    /// so the first capture in such an app can still fall back to copying.
    static func enableElectronAccessibility(pid: pid_t) {
        guard electronAppsPrepared.insert(pid).inserted else { return }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid),
                                     "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    /// Reads the selection the way ⌘C does, for apps that hide it from
    /// Accessibility, then puts the clipboard back as it was.
    static func copySelection(completion: @escaping (String?) -> Void) {
        let pasteboard = NSPasteboard.general
        let saved = pendingClipboard?.changeCount == pasteboard.changeCount
            ? pendingClipboard!.items : snapshot(pasteboard)
        let before = pasteboard.changeCount
        pressKey(8, flags: .maskCommand) // C

        func poll(_ waited: TimeInterval) {
            if pasteboard.changeCount != before {
                let text = pasteboard.string(forType: .string)
                restore(saved, to: pasteboard)
                pendingClipboard = nil
                completion(text)
            } else if waited >= 0.6 {
                completion(nil)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { poll(waited + 0.03) }
            }
        }
        poll(0)
    }

    /// Pastes into whatever is focused and leaves `result` on the clipboard, so
    /// nothing is lost when the target turns out not to take a paste.
    static func paste(_ payload: String, leavingOnClipboard result: String) {
        let pasteboard = NSPasteboard.general
        pendingClipboard = nil
        pasteboard.clearContents()
        pasteboard.setString(payload, forType: .string)
        let owned = pasteboard.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            pressCommandV()
            guard payload != result else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                guard pasteboard.changeCount == owned else { return }
                pasteboard.clearContents()
                pasteboard.setString(result, forType: .string)
            }
        }
    }

    /// → collapses a selection to its end in practically every text field.
    static func pressRightArrow() { pressKey(124, flags: []) }

    // MARK: Paste now, tidy after

    /// Text that was just pasted: where it sits, and the whole field as it was
    /// then. Both must still hold before the text is replaced.
    struct Landing {
        let selection: Selection
        let fieldValue: String
    }

    /// The focused field's text and caret. Nil for password fields, very long
    /// fields, fields that hide their text, and while something is selected.
    private static func caretState() -> (element: AXUIElement, value: String, caret: Int)? {
        guard let element = focusedElement() else { return nil }
        // Bound every read: a slow app must never stall a dictation.
        AXUIElementSetMessagingTimeout(element, 0.25)
        var subrole: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        guard subrole as? String != "AXSecureTextField" else { return nil }

        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let value = valueRef as? String, value.utf16.count <= 30_000 else { return nil }

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let axRange = rangeRef, CFGetTypeID(axRange) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        // swiftlint:disable:next force_cast
        guard AXValueGetValue(axRange as! AXValue, .cfRange, &range), range.length == 0 else { return nil }
        return (element, value, range.location)
    }

    /// Where `payload` sits when it ends exactly at the caret of the focused
    /// field. Read-only: nothing is selected or moved.
    static func landing(of payload: String) -> Landing? {
        guard let state = caretState(),
              let span = SwapPlan.span(of: payload, in: state.value, caret: state.caret) else { return nil }
        return Landing(selection: Selection(element: state.element,
                                            range: CFRange(location: span.location, length: span.length),
                                            text: payload),
                       fieldValue: state.value)
    }

    static let swapSelectionRetryAt: TimeInterval = 0.15
    static let swapSelectionCeiling: TimeInterval = 0.5

    /// Does the focused field now hold exactly the swapped text?
    static func confirmsSwap(_ landing: Landing, with text: String) -> Bool {
        guard let element = focusedElement(), CFEqual(element, landing.selection.element) else { return false }
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let value = valueRef as? String else { return false }
        let span = NSRange(location: landing.selection.range.location, length: landing.selection.range.length)
        return value == SwapPlan.expected(after: text, of: span, in: landing.fieldValue)
    }

    /// Replaces a landed paste with `text`, or reports why the field was left
    /// alone. Unlike `insert(replacing:)` this never falls back to inserting at
    /// the caret, which would leave the old and new text side by side.
    ///
    /// The text is replaced only when the same field is still focused, holds
    /// exactly what it held after the paste, and reads the selection back as
    /// the pasted words.
    static func replace(_ landing: Landing,
                        with text: String,
                        viaAccessibility: Bool,
                        shouldInsert: @escaping () -> Bool,
                        completion: @escaping (String?) -> Void) {
        let selection = landing.selection
        guard let element = focusedElement(), CFEqual(element, selection.element) else {
            return completion("focus_moved")
        }
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let value = valueRef as? String else { return completion("unreadable") }
        guard value == landing.fieldValue, isIntact(selection) else { return completion("edited") }
        guard restore(selection) else { return completion("select_failed") }

        func collapse() {
            var end = CFRange(location: selection.range.location + selection.range.length, length: 0)
            if let axRange = AXValueCreate(.cfRange, &end) {
                AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, axRange)
            }
        }

        func selectionReadsBack() -> Bool {
            var ref: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &ref) == .success
                && ref as? String == selection.text
        }

        /// Why the selection never read back. Only a field that is still
        /// focused and unchanged counts against the app; anything else was the
        /// user moving on, and their caret is left where they put it.
        func unconfirmedReason() -> String {
            guard let focused = focusedElement(), CFEqual(focused, element) else { return "focus_moved" }
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &ref) == .success,
                  ref as? String == landing.fieldValue else { return "edited" }
            return "select_unconfirmed"
        }

        // Web views apply a selection a moment after accepting it, and now and
        // then drop the first request while painting. Ask once more partway
        // through, and allow half a second before leaving the words as spoken.
        var askedAgain = false
        func confirm(_ waited: TimeInterval) {
            guard shouldInsert() else { collapse(); return }
            guard selectionReadsBack() else {
                if waited >= Self.swapSelectionCeiling {
                    let reason = unconfirmedReason()
                    if reason == "select_unconfirmed" { collapse() }
                    return completion(reason)
                }
                if waited >= Self.swapSelectionRetryAt, !askedAgain {
                    askedAgain = true
                    // Never re-select over someone who has typed or moved on in
                    // the meantime: that would pull their caret back mid-word.
                    let reason = unconfirmedReason()
                    guard reason == "select_unconfirmed" else { return completion(reason) }
                    _ = restore(selection)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { confirm(waited + 0.03) }
                return
            }
            // The words are selected. Replace them only if nothing else changed
            // while the selection was settling.
            let state = unconfirmedReason()
            guard state == "select_unconfirmed" else {
                // Still focused but edited: do not leave words selected under a typing hand.
                if state == "edited" { collapse() }
                return completion(state)
            }
            if viaAccessibility, setSelectedText(text), confirmLanded(text) {
                Log.write("  → tidied in place (accessibility)")
                return completion(nil)
            }
            insertViaClipboard(text, shouldInsert: {
                // A dictation cancelled in this instant must not leave its words selected.
                let wanted = shouldInsert()
                if !wanted { collapse() }
                return wanted
            }) { posted in
                Log.write(posted ? "  → tidied in place (⌘V posted)" : "  → tidy paste interrupted by a newer copy")
                if !posted { collapse() }
                completion(posted ? nil : "paste_interrupted")
            }
        }
        confirm(0)
    }

    // MARK: Insertion

    /// `pasteOverSelection` skips the Accessibility write when replacing: Slack
    /// and Outlook accept it, report the new text, then discard it. A rewrite
    /// often ends like the original, so the tail check can't catch that.
    static func insert(_ text: String,
                       atEndOfField: Bool,
                       replacing selection: Selection? = nil,
                       pasteOverSelection: Bool = false,
                       shouldInsert: @escaping () -> Bool = { true },
                       completion: @escaping (Outcome) -> Void) {
        guard shouldInsert() else { return }
        let app = frontmostAppName()
        let remote = RemoteScreen.isRemote(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        Log.write("insert → \(app ?? "?") · \(describeFocus()) · trusted=\(isTrusted) · remote=\(remote)")

        // A remote screen is a picture of another Mac: no local field to write
        // into, so go straight to a paste that the far side receives.
        if remote {
            insertViaClipboard(text, remote: true, shouldInsert: shouldInsert) { posted in
                Log.write(posted ? "  → remote screen paste (⌘V posted), clipboard kept"
                                : "  → paste interrupted by a newer copy")
                completion(Outcome(method: posted ? (isTrusted ? .clipboard : .blocked) : .interrupted, app: app,
                                   payload: text))
            }
            return
        }

        // Deliberately NOT gated on isTrusted. That check has been observed to keep
        // returning false for the lifetime of a process that started before the
        // grant was given — which produced exactly this symptom: recording works
        // (the event tap gets re-armed) but nothing is ever written.
        var payload = text

        // Replacing a selection wins over appending: the user highlighted
        // something specific and expects exactly that to be swapped out.
        if let selection, restore(selection) {
            if !pasteOverSelection, setSelectedText(payload), confirmLanded(payload) {
                Log.write("  → replaced selection (\(selection.range.length) chars)")
                completion(Outcome(method: .accessibility, app: app, payload: payload))
                return
            }
            // The selection is restored, so a paste will overwrite it too.
            insertViaClipboard(payload, shouldInsert: shouldInsert) { posted in
                Log.write(posted ? "  → replaced selection via paste" : "  → paste interrupted by a newer copy")
                completion(Outcome(method: posted ? (isTrusted ? .clipboard : .blocked) : .interrupted, app: app,
                                   payload: payload))
            }
            return
        }

        // Move the caret to the end FIRST, independently of how the text gets in.
        // Plenty of apps let us set the selection range but not the selected text,
        // and those must still receive the words after what is already there —
        // otherwise a ⌘V fallback drops them at the caret, which is how dictation
        // ends up interleaved through a half-written sentence.
        if atEndOfField, let existing = moveCaretToEnd() {
            if let last = existing.last, !last.isWhitespace {
                payload = " " + text
            }
        }

        let forceClipboard = ProcessInfo.processInfo.environment["H2T_FORCE_CLIPBOARD"] != nil
        if !forceClipboard, setSelectedText(payload), confirmLanded(payload) {
            Log.write("  → accessibility, confirmed")
            completion(Outcome(method: .accessibility, app: app, payload: payload))
            return
        }

        insertViaClipboard(payload, shouldInsert: shouldInsert) { posted in
            let trusted = isTrusted
            Log.write(posted ? "  → clipboard fallback (⌘V posted), trusted=\(trusted)"
                            : "  → paste interrupted by a newer copy")
            completion(Outcome(method: posted ? (trusted ? .clipboard : .blocked) : .interrupted, app: app,
                               payload: payload))
        }
    }

    /// Did the Accessibility write actually take? Several apps — web views in
    /// particular — return success from the setter and change nothing. If the
    /// field cannot be read back at all we have to take the setter at its word.
    private static func confirmLanded(_ payload: String) -> Bool {
        guard let readback = focusedFieldValue() else { return true }
        let needle = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        let tail = String(needle.suffix(24))
        return readback.contains(tail)
    }

    private static func focusedElement(inApp pid: pid_t) -> AXUIElement? {
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid),
                                            kAXFocusedUIElementAttribute as CFString,
                                            &focusedRef) == .success,
              let focusedValue = focusedRef,
              CFGetTypeID(focusedValue) == AXUIElementGetTypeID()
        else { return nil }
        // swiftlint:disable:next force_cast
        return (focusedValue as! AXUIElement)
    }

    private static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system,
                                            kAXFocusedUIElementAttribute as CFString,
                                            &focusedRef) == .success,
              let focusedValue = focusedRef,
              CFGetTypeID(focusedValue) == AXUIElementGetTypeID()
        else { return nil }
        // swiftlint:disable:next force_cast
        return (focusedValue as! AXUIElement)
    }

    /// Places the caret after the last character of the focused field.
    /// Returns the field's existing contents, or nil if the field would not cooperate.
    private static func moveCaretToEnd() -> String? {
        guard let element = focusedElement() else { return nil }

        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let existing = valueRef as? String
        else { return nil }

        var range = CFRange(location: existing.utf16.count, length: 0)
        guard let axRange = AXValueCreate(.cfRange, &range),
              AXUIElementSetAttributeValue(element,
                                           kAXSelectedTextRangeAttribute as CFString,
                                           axRange) == .success
        else { return nil }

        return existing
    }

    /// Writes straight into the field's selection. Returns false if the element
    /// does not accept text this way (terminals, canvases, most web views).
    private static func setSelectedText(_ payload: String) -> Bool {
        guard let element = focusedElement() else { return false }

        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element,
                                             kAXSelectedTextAttribute as CFString,
                                             &settable) == .success,
              settable.boolValue
        else { return false }

        return AXUIElementSetAttributeValue(element,
                                            kAXSelectedTextAttribute as CFString,
                                            payload as CFTypeRef) == .success
    }

    private static func insertViaClipboard(_ text: String,
                                           remote: Bool = false,
                                           shouldInsert: @escaping () -> Bool,
                                           completion: @escaping (Bool) -> Void) {
        let pasteboard = NSPasteboard.general
        // Back-to-back dictations inherit the original clipboard, not the text
        // from the preceding paste whose delayed restore is still pending.
        let saved = pendingClipboard?.changeCount == pasteboard.changeCount
            ? pendingClipboard!.items : snapshot(pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let ownedChangeCount = pasteboard.changeCount
        pendingClipboard = (ownedChangeCount, saved)

        DispatchQueue.main.asyncAfter(deadline: .now() + RemoteScreen.pasteDelay(remote: remote)) {
            guard shouldInsert() else {
                if pasteboard.changeCount == ownedChangeCount {
                    restore(saved, to: pasteboard)
                    pendingClipboard = nil
                }
                return
            }
            // Another copy while we were waiting must not be pasted by H2T.
            guard pasteboard.changeCount == ownedChangeCount else {
                completion(false)
                return
            }
            if remote { pressCommandVForRemote() } else { pressCommandV() }

            // Report success as soon as the paste is on its way. The clipboard
            // still has to be handed back, but the target app has the text by
            // now — making the UI wait for the restore left the panel sitting
            // there saying "Transcribing" after the words had already appeared.
            completion(true)

            // Leave the dictation on the clipboard for a remote screen: the far
            // Mac may still be fetching it, and restoring now could make it
            // paste the old contents. It also lets ⌘V be pressed again there.
            if remote {
                pendingClipboard = nil
                return
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                // Never overwrite a newer user copy or the next dictation.
                if pasteboard.changeCount == ownedChangeCount {
                    restore(saved, to: pasteboard)
                    pendingClipboard = nil
                }
            }
        }
    }

    private static func pressCommandV() { pressKey(9, flags: .maskCommand) }

    private static func pressKey(_ key: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitLocalKeyboardEvents],
            state: .eventSuppressionStateSuppressionInterval)

        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        else { return }

        down.flags = flags
        up.flags = flags
        // A dictation key may be held right now; this keystroke is not the user's.
        DoubleTapRightCommand.noteSyntheticKeyDown()
        down.post(tap: .cgAnnotatedSessionEventTap)
        up.post(tap: .cgAnnotatedSessionEventTap)
    }

    /// Screen Sharing forwards modifiers only when it sees the modifier key
    /// itself change, so a V event merely flagged with ⌘ arrives on the far Mac
    /// as a plain "v". Press a real left Command (a flags-changed event), then
    /// V, then release Command, with short gaps so each step crosses in order.
    private static func pressCommandVForRemote() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let commandKey: CGKeyCode = 55
        let vKey: CGKeyCode = 9
        // Device bit for the LEFT Command key, as a real key press carries.
        let leftCommand = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x8)

        func post(_ key: CGKeyCode, down: Bool, flags: CGEventFlags, modifier: Bool) {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            else { return }
            if modifier { event.type = .flagsChanged }
            event.flags = flags
            event.post(tap: .cgAnnotatedSessionEventTap)
        }

        let steps: [() -> Void] = [
            { post(commandKey, down: true, flags: leftCommand, modifier: true) },
            { DoubleTapRightCommand.noteSyntheticKeyDown(); post(vKey, down: true, flags: leftCommand, modifier: false) },
            { post(vKey, down: false, flags: leftCommand, modifier: false) },
            { post(commandKey, down: false, flags: [], modifier: true) },
        ]
        for (index, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04 * Double(index), execute: step)
        }
    }

    // MARK: Clipboard preservation

    private typealias Item = [NSPasteboard.PasteboardType: Data]
    private static var pendingClipboard: (changeCount: Int, items: [Item])?

    private static func snapshot(_ pasteboard: NSPasteboard) -> [Item] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var stored: Item = [:]
            for type in item.types {
                if let data = item.data(forType: type) { stored[type] = data }
            }
            return stored
        }
    }

    private static func restore(_ items: [Item], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let rebuilt = items.map { stored -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in stored { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(rebuilt)
    }
}
