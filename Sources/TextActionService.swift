import Cocoa

/// Proofread, Make Professional and Write as Email on text selected in any app.
///
/// Two ways in. Right-click ▸ Services (build.sh declares the entries) sends the
/// text with the action already chosen. The refine shortcut — a key combo or a
/// mouse button, set in H2T's menu — works in apps whose right-click menu has
/// no Services: it reads the selection itself and lets you pick the action.
///
/// Either way the result opens in a pop-up to update the selection with, insert
/// after it, copy, or drop. Writing back goes through Inserter, the path that
/// already replaces a highlight with dictation.
final class TextActionService: NSObject {
    /// True while a dictation owns the panel.
    var isDictating: () -> Bool = { false }
    /// The app owns the Escape watcher; it is on while an action runs.
    var onRunningChanged: (Bool) -> Void = { _ in }
    /// Copied and written-back text joins Recent, so ⌃⌥V can paste it again.
    var onResult: (String) -> Void = { _ in }

    /// How a result can go back where the text came from.
    private enum Target {
        /// Accessibility can put the selection back; checked unchanged, then pasted over.
        case selection(Inserter.Selection)
        /// Editable but closed to Accessibility: paste over the selection.
        case paste
        /// Read-only text: copy only.
        case none
    }

    private struct Request {
        let text: String
        let source: NSRunningApplication?
        let target: Target
        let anchor: NSPoint
    }

    private let hud: HUD
    private let panel = TextActionPanel()
    private var task: RefinementTask?
    private var request: Request?
    private var generation = 0
    private var isCapturing = false
    /// macOS brings H2T to the front to serve a request, so the app the text
    /// came from is the one that was in front before that.
    private var lastOtherApp = NSWorkspace.shared.frontmostApplication
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    init(hud: HUD) {
        self.hud = hud
        super.init()
        if lastOtherApp?.processIdentifier == ownPID { lastOtherApp = nil }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != self.ownPID else { return }
            self.lastOtherApp = app
        }
        panel.onChoose = { [weak self] action in self?.start(action, near: nil) }
        panel.onCopy = { [weak self] text in
            Self.copyToClipboard(text)
            self?.onResult(text)
            Log.write("  → result copied")
            self?.request = nil
        }
        panel.onUpdate = { [weak self] text in self?.writeBack(text, insertAfter: false) }
        panel.onInsert = { [weak self] text in self?.writeBack(text, insertAfter: true) }
        panel.onDismiss = { [weak self] in
            guard let self else { return }
            if !self.cancel() { self.request = nil }
        }
    }

    // MARK: Ways in

    /// The NSMessage of every NSServices entry.
    @objc func refineSelection(_ pboard: NSPasteboard, userData: String?,
                               error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let action = TextAction(rawValue: userData ?? "") else { return }
        let text = pboard.string(forType: .string) ?? ""
        let pointer = NSEvent.mouseLocation
        let source = lastOtherApp
        // The source app is blocked until this returns, so it could not answer
        // the Accessibility reads of its selection yet.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.preflight(text) else { return }
            let captured = source.flatMap { Inserter.captureSelection(inApp: $0.processIdentifier) }
                .flatMap { TextAction.sameText($0.text, text) ? $0 : nil }
            self.cancel()
            self.request = Request(text: text, source: source, target: Self.target(for: captured), anchor: pointer)
            self.start(action, near: pointer)
        }
    }

    /// The refine shortcut, the mouse button, or H2T's menu: read the
    /// selection in the front app, then offer the actions.
    func refineFromShortcut(waitForKeysUp: Bool) {
        guard !isCapturing else { return }
        guard let source = NSWorkspace.shared.frontmostApplication, source.processIdentifier != ownPID else { return }
        guard !isDictating() else { return hud.flashTarget("Finish dictating first", for: 3) }
        isCapturing = true
        cancel()
        panel.close()
        whenModifiersReleased(enabled: waitForKeysUp) { [weak self] in
            self?.capture(from: source) { text, target, bounds in
                guard let self else { return }
                self.isCapturing = false
                guard let text else { return self.notice("Select some text first") }
                guard self.preflight(text) else { return }
                let anchor = bounds.map { NSPoint(x: $0.minX, y: $0.minY) } ?? NSEvent.mouseLocation
                self.request = Request(text: text, source: source, target: target, anchor: anchor)
                Log.write("text actions offered chars=\(text.count) app=\(source.localizedName ?? "?") "
                    + "target=\(Self.describe(target))")
                self.panel.showChoices(original: text, near: anchor)
            }
        }
    }

    /// Stops a running action and its pop-up. Returns whether one was running.
    @discardableResult
    func cancel() -> Bool {
        guard let task else { return false }
        generation += 1
        task.cancel()
        self.task = nil
        request = nil
        onRunningChanged(false)
        panel.close()
        Log.write("text action cancelled")
        return true
    }

    // MARK: Capture

    /// A synthetic ⌘C must not merge with the shortcut's own ⌃⌥ still held.
    private func whenModifiersReleased(enabled: Bool, waited: TimeInterval = 0, _ body: @escaping () -> Void) {
        let held = CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        guard enabled, !held.isEmpty, waited < 1 else { return body() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            self?.whenModifiersReleased(enabled: enabled, waited: waited + 0.03, body)
        }
    }

    /// Accessibility first: it leaves the clipboard alone and can write back
    /// precisely. Apps that hide their text from it are read with ⌘C instead.
    private func capture(from source: NSRunningApplication,
                         completion: @escaping (String?, Target, NSRect?) -> Void) {
        Inserter.enableElectronAccessibility(pid: source.processIdentifier)
        if let selection = Inserter.captureSelection(inApp: source.processIdentifier) {
            return completion(selection.text, Self.target(for: selection), Inserter.selectionBounds(selection))
        }
        Inserter.copySelection { text in
            let found = text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? text : nil
            completion(found, found == nil ? .none : .paste, nil)
        }
    }

    private static func target(for selection: Inserter.Selection?) -> Target {
        guard let selection else { return .none }
        if Inserter.canReplace(selection) { return .selection(selection) }
        return Inserter.looksEditable(selection) ? .paste : .none
    }

    private static func describe(_ target: Target) -> String {
        switch target {
        case .selection: return "ax"
        case .paste:     return "paste"
        case .none:      return "copy-only"
        }
    }

    // MARK: Run

    private func preflight(_ text: String) -> Bool {
        guard !isDictating() else {
            hud.flashTarget("Finish dictating first", for: 3)
            return false
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            notice("Select some text first")
            return false
        }
        guard text.count <= TextAction.maximumLength else {
            notice("Selection is too long — keep it under 20,000 characters")
            return false
        }
        let provider = Defaults.currentRefinementProvider
        guard CLIRefiner.isAvailable(provider) else {
            notice("\(provider.menuTitle) is not installed — pick another Refinement engine")
            return false
        }
        return true
    }

    /// `near` opens a new pop-up there; nil carries on in the one showing.
    private func start(_ action: TextAction, near anchor: NSPoint?) {
        guard let request else { return }
        let provider = Defaults.currentRefinementProvider
        let wantsVoice = VoiceGuide.isEnabled && action.usesVoice
        let voiceGuide = wantsVoice ? VoiceGuide.current() : nil
        // "By Claude Code · your voice" — or why it isn't.
        let by = "By \(provider.title)" + (voiceGuide != nil ? " · your voice"
            : wantsVoice ? " · \(VoiceGuide.skillName) not found, default voice" : "")
        generation += 1
        let current = generation
        Log.write("text action \(action.rawValue) requested chars=\(request.text.count) engine=\(provider.rawValue) "
            + "app=\(request.source?.localizedName ?? "?") target=\(Self.describe(request.target)) "
            + "voice=\(voiceGuide != nil ? "on" : wantsVoice ? "missing" : "off")")

        panel.showProgress(title: action.title,
                           message: "\(action.progressTitle) with \(provider.title)\(voiceGuide != nil ? " in your voice" : "")…",
                           original: request.text, near: anchor)
        onRunningChanged(true)

        task = CLIRefiner.transform(request.text, action: action, provider: provider,
                                    voiceGuide: voiceGuide) { [weak self] outcome in
            guard let self, self.generation == current else { return }
            self.task = nil
            self.onRunningChanged(false)
            switch outcome {
            case .failure(let reason):
                Log.write("  text action failed — \(reason)")
                self.panel.showFailure("\(reason) — nothing changed")
            case .success(let result):
                switch request.target {
                case .selection:
                    self.panel.showResult(result, note: "\(by) · editable", canWriteBack: true)
                case .paste:
                    self.panel.showResult(result, note: "\(by) · Update and Insert paste, and leave it on the clipboard",
                                          canWriteBack: true)
                case .none:
                    self.panel.showResult(result, note: "\(by) · this text can't be edited, so copy it",
                                          canWriteBack: false)
                }
            }
        }
    }

    // MARK: Write back

    /// Puts the source app back in front, then replaces the selection or adds
    /// the result after it. Accessibility writes only if the selection is
    /// unchanged; otherwise the result goes to the clipboard instead.
    private func writeBack(_ text: String, insertAfter: Bool) {
        let request = self.request
        self.request = nil
        onResult(text)
        guard let request, let source = request.source else {
            return leaveOnClipboard(text, "Copied — press ⌘V to paste")
        }
        if #available(macOS 14.0, *) {
            NSApp.yieldActivation(to: source)
            source.activate()
        } else {
            source.activate(options: .activateIgnoringOtherApps)
        }
        let verb = insertAfter ? "insert" : "update"

        switch request.target {
        case .none:
            leaveOnClipboard(text, "Copied — press ⌘V to paste")

        case .selection(let selection):
            waitUntil({ Inserter.isIntact(selection) }) { [weak self] intact in
                guard let self else { return }
                guard intact else {
                    Log.write("  → selection changed meanwhile; result left on clipboard")
                    return self.leaveOnClipboard(text, "The selection changed — copied, press ⌘V to paste")
                }
                let end = Inserter.Selection(
                    element: selection.element,
                    range: CFRange(location: selection.range.location + selection.range.length, length: 0),
                    text: "")
                // Accessibility puts the selection back; the text goes in by
                // paste, which every editor handles, and the clipboard is restored.
                Log.write("  → \(verb) via paste over the restored selection")
                Inserter.insert(insertAfter ? TextAction.insertionSeparator(after: selection.text) + text : text,
                                atEndOfField: false, replacing: insertAfter ? end : selection,
                                pasteOverSelection: true) { [weak self] outcome in
                    self?.report(outcome)
                }
            }

        case .paste:
            waitUntil({ NSWorkspace.shared.frontmostApplication?.processIdentifier == source.processIdentifier }) {
                [weak self] front in
                guard let self else { return }
                guard front else { return self.leaveOnClipboard(text, "Copied — press ⌘V to paste") }
                Log.write("  → \(verb) via paste; result left on clipboard")
                // A moment for the app to put its selection back in focus.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    if insertAfter {
                        Inserter.pressRightArrow()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            Inserter.paste(TextAction.insertionSeparator(after: request.text) + text,
                                           leavingOnClipboard: text)
                        }
                    } else {
                        Inserter.paste(text, leavingOnClipboard: text)
                    }
                }
            }
        }
    }

    private func report(_ outcome: Inserter.Outcome) {
        switch outcome.method {
        case .accessibility, .clipboard:
            break
        case .blocked:
            notice("Grant Accessibility to H2T so it can write into apps", for: 4)
            Inserter.requestTrust()
        case .interrupted:
            notice("Clipboard changed — press ⌃⌥V to paste the result", for: 4)
        }
    }

    private func waitUntil(_ condition: @escaping () -> Bool, waited: TimeInterval = 0,
                           _ completion: @escaping (Bool) -> Void) {
        if condition() { return completion(true) }
        guard waited < 1.5 else { return completion(false) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.waitUntil(condition, waited: waited + 0.05, completion)
        }
    }

    private func leaveOnClipboard(_ text: String, _ message: String) {
        Self.copyToClipboard(text)
        notice(message, for: 4)
    }

    private func notice(_ message: String, for seconds: TimeInterval = 3) {
        hud.apply(.notice(message))
        hud.collapse(after: seconds)
    }

    private static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
