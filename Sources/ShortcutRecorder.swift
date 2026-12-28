import Cocoa

/// Records a new refine trigger: the next key combo, or the next click of a
/// mouse button other than left and right. The caller pauses H2T's own hot
/// keys and mouse trigger meanwhile, or the old ones would fire instead.
final class ShortcutRecorder: NSObject, NSWindowDelegate {
    enum Kind { case keyboard, mouse }
    enum Result { case key(KeyCombo), mouse(Int), turnOff, cancelled }

    private var panel: NSPanel?
    private var monitor: Any?
    private var completion: ((Result) -> Void)?
    private let prompt = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let problem = NSTextField(labelWithString: "")

    func record(_ kind: Kind, current: String, completion: @escaping (Result) -> Void) {
        finish(.cancelled)
        self.completion = completion
        let panel = ensurePanel()
        switch kind {
        case .keyboard:
            panel.title = "Refine Keyboard Shortcut"
            prompt.stringValue = "Press the new shortcut"
            detail.stringValue = """
                Now: \(current). Use ⌘, ⌃ or ⌥ with a key, or a function key such as F13. \
                It works on every keyboard. Logi Options+ and G HUB can send it from any key or mouse button.
                """
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handleKey(event)
                return nil
            }
        case .mouse:
            panel.title = "Refine Mouse Button"
            prompt.stringValue = "Click the mouse button to use"
            detail.stringValue = """
                Now: \(current). Any button except left and right; side buttons are usually 4 and 5. \
                That button then opens H2T only.
                """
            monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] event in
                self?.handleMouse(event)
                return nil
            }
        }
        problem.stringValue = ""
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func handleKey(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let code = UInt32(event.keyCode)
        if code == 53, flags.intersection([.command, .control, .option, .shift]).isEmpty {
            return finish(.cancelled)
        }
        var modifiers: KeyCombo.Modifiers = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        let name = KeyCombo.functionKeys[code] ?? KeyCombo.specialKeyNames[code]
            ?? event.charactersIgnoringModifiers?.uppercased() ?? "Key \(code)"
        let combo = KeyCombo(keyCode: code, modifiers: modifiers, keyName: name)
        if let message = combo.verdict.message {
            problem.stringValue = message
            NSSound.beep()
            return
        }
        finish(.key(combo))
    }

    private func handleMouse(_ event: NSEvent) {
        guard RefineShortcut.isAllowedMouseButton(event.buttonNumber) else { return }
        finish(.mouse(event.buttonNumber))
    }

    @objc private func turnOff() { finish(.turnOff) }
    @objc private func cancel() { finish(.cancelled) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        finish(.cancelled)
        return false
    }

    private func finish(_ result: Result) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel?.orderOut(nil)
        let completion = self.completion
        self.completion = nil
        completion?(result)
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 170),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self

        prompt.font = .systemFont(ofSize: 15, weight: .semibold)
        prompt.alignment = .center
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        problem.font = .systemFont(ofSize: 11, weight: .medium)
        problem.textColor = .systemRed
        problem.alignment = .center

        let turnOff = NSButton(title: "Turn Off", target: self, action: #selector(turnOff))
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        let buttons = NSStackView(views: [turnOff, cancel])
        buttons.spacing = 8

        let stack = NSStackView(views: [prompt, detail, problem, buttons])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            detail.widthAnchor.constraint(equalToConstant: 380),
        ])
        panel.contentView = content
        self.panel = panel
        return panel
    }
}
