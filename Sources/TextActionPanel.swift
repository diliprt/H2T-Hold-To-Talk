import Cocoa

/// The refine pop-up. Opened from the shortcut it first shows the selected text
/// and the actions to pick from; from right-click Services it starts with the
/// progress. Then the rewritten text — editable — to update the selection with,
/// insert after it, copy, or drop.
final class TextActionPanel: NSObject, NSWindowDelegate {
    var onChoose: (TextAction) -> Void = { _ in }
    var onCopy: (String) -> Void = { _ in }
    var onUpdate: (String) -> Void = { _ in }
    var onInsert: (String) -> Void = { _ in }
    /// Cancel, Escape or the title-bar button.
    var onDismiss: () -> Void = {}

    private static let width: CGFloat = 520
    private static let inset: CGFloat = 14
    private static let font = NSFont.systemFont(ofSize: 13)

    private var panel: NSPanel?
    private let scroll = NSTextView.scrollableTextView()
    // swiftlint:disable:next force_cast
    private lazy var textView = scroll.documentView as! NSTextView
    private let spinner = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "")
    private lazy var cancelButton = NSButton(title: "Cancel", target: self, action: #selector(dismiss))
    private lazy var actionButtons: [NSButton] = TextAction.allCases.enumerated().map { index, action in
        let button = NSButton(title: action.title, target: self, action: #selector(choose(_:)))
        button.tag = index
        button.keyEquivalent = "\(index + 1)"
        button.toolTip = "\(action.title) (\(index + 1))"
        return button
    }
    /// The same setting as the menu's Write in My Voice: either changes both.
    private lazy var voiceCheckbox: NSButton = {
        let box = NSButton(checkboxWithTitle: "In my voice", target: self, action: #selector(toggleVoice))
        box.keyEquivalent = "v"
        return box
    }()
    private var voiceObserver: NSObjectProtocol?
    private lazy var copyButton = NSButton(title: "Copy", target: self, action: #selector(copyText))
    private lazy var insertButton = NSButton(title: "Insert", target: self, action: #selector(insertText))
    private lazy var updateButton = NSButton(title: "Update", target: self, action: #selector(updateText))

    var isVisible: Bool { panel?.isVisible == true }

    /// Shortcut path: the selection, and the actions to choose from.
    func showChoices(original: String, near point: NSPoint) {
        let panel = ensurePanel()
        panel.title = "Refine with H2T"
        setText(original, color: .secondaryLabelColor, editable: false)
        stopSpinner()
        setStatus("", color: .secondaryLabelColor)
        show(buttons: actionButtons, defaultButton: nil)
        refreshVoice()
        voiceCheckbox.isHidden = false
        fit(anchor: point)
        present(panel)
    }

    /// `near` opens a new pop-up there; nil keeps the one already showing.
    func showProgress(title: String, message: String, original: String, near point: NSPoint?) {
        let panel = ensurePanel()
        panel.title = title
        setText(original, color: .tertiaryLabelColor, editable: false)
        spinner.isHidden = false
        spinner.startAnimation(nil)
        setStatus(message, color: .secondaryLabelColor)
        show(buttons: [], defaultButton: nil)
        fit(anchor: point)
        if !panel.isVisible || point != nil { present(panel) }
    }

    /// `canWriteBack` offers Update and Insert; `note` says how they'll land.
    func showResult(_ text: String, note: String, canWriteBack: Bool) {
        guard let panel, panel.isVisible else { return }
        setText(text, color: .labelColor, editable: true)
        stopSpinner()
        setStatus(note, color: .secondaryLabelColor)
        show(buttons: canWriteBack ? [copyButton, insertButton, updateButton] : [copyButton],
             defaultButton: canWriteBack ? updateButton : copyButton)
        fit(anchor: nil)
        // Return takes the default until you click into the text to edit it.
        panel.makeFirstResponder(nil)
    }

    func showFailure(_ message: String) {
        guard let panel, panel.isVisible else { return }
        textView.textColor = .secondaryLabelColor
        stopSpinner()
        setStatus(message, color: .systemRed)
        show(buttons: [], defaultButton: cancelButton)
    }

    func close() {
        stopSpinner()
        panel?.orderOut(nil)
    }

    // MARK: Actions

    @objc private func toggleVoice() {
        UserDefaults.standard.set(voiceCheckbox.state == .on, forKey: VoiceGuide.enabledKey)
        Log.write("voice skill \(VoiceGuide.skillName) \(VoiceGuide.isEnabled ? "on" : "off") (pop-up)")
    }

    private func refreshVoice() {
        let found = VoiceGuide.folder() != nil
        voiceCheckbox.state = VoiceGuide.isEnabled ? .on : .off
        // Still switchable off when the skill has gone missing.
        voiceCheckbox.isEnabled = found || VoiceGuide.isEnabled
        voiceCheckbox.toolTip = found
            ? "Make Professional and Write as Email follow your \(VoiceGuide.skillName) skill (V). Same as H2T's menu ▸ Refine Text."
            : "\(VoiceGuide.skillName) skill not found"
    }

    @objc private func choose(_ sender: NSButton) {
        onChoose(TextAction.allCases[sender.tag])
    }

    @objc private func copyText() {
        onCopy(textView.string)
        copyButton.title = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.close() }
    }

    @objc private func updateText() {
        let text = textView.string
        close()
        onUpdate(text)
    }

    @objc private func insertText() {
        let text = textView.string
        close()
        onInsert(text)
    }

    @objc private func dismiss() {
        close()
        onDismiss()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismiss()
        return false
    }

    // MARK: Layout

    private let bar = NSStackView()

    /// Cancel always comes first; the default button sits rightmost, as macOS
    /// dialogs put it.
    private func show(buttons: [NSButton], defaultButton: NSButton?) {
        voiceCheckbox.isHidden = true
        for view in bar.arrangedSubviews where view !== spinner && view !== status && view !== voiceCheckbox {
            bar.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        copyButton.title = "Copy"
        for button in [cancelButton] + buttons {
            button.bezelStyle = .rounded
            bar.addArrangedSubview(button)
        }
        panel?.defaultButtonCell = defaultButton?.cell as? NSButtonCell
    }

    private func present(_ panel: NSPanel) {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
    }

    private func setText(_ text: String, color: NSColor, editable: Bool) {
        textView.isEditable = editable
        textView.string = text
        textView.font = Self.font
        textView.textColor = color
        textView.scrollToBeginningOfDocument(nil)
    }

    private func setStatus(_ message: String, color: NSColor) {
        status.stringValue = message
        status.textColor = color
        status.toolTip = message.isEmpty ? nil : message
    }

    private func stopSpinner() {
        spinner.stopAnimation(nil)
        spinner.isHidden = true
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 360, height: 150)
        panel.delegate = self

        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: 4)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        status.font = .systemFont(ofSize: 11)
        status.lineBreakMode = .byTruncatingTail
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cancelButton.keyEquivalent = "\u{1b}"

        bar.orientation = .horizontal
        bar.distribution = .fill
        bar.spacing = 8
        bar.addArrangedSubview(spinner)
        bar.addArrangedSubview(voiceCheckbox)
        bar.addArrangedSubview(status)
        voiceCheckbox.isHidden = true
        // The menu toggle writes the same default; follow it while open.
        voiceObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, !self.voiceCheckbox.isHidden else { return }
            let on: NSControl.StateValue = VoiceGuide.isEnabled ? .on : .off
            if self.voiceCheckbox.state != on { self.refreshVoice() }
        }
        bar.setCustomSpacing(16, after: status)

        let content = NSView()
        panel.contentView = content
        for view in [scroll, bar] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.inset),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.inset),
            bar.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.inset),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.inset),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
        self.panel = panel
        return panel
    }

    /// Grows to fit the text, up to a limit past which it scrolls. A new panel
    /// opens just below `anchor`; otherwise the top edge stays where it is.
    private func fit(anchor: NSPoint?) {
        guard let panel else { return }
        let textWidth = Self.width - 2 * Self.inset - 2 * (textView.textContainer?.lineFragmentPadding ?? 5)
            - NSScroller.scrollerWidth(for: .regular, scrollerStyle: scroll.scrollerStyle)
        let measured = (textView.string as NSString).boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: Self.font]).height
        let textHeight = min(max(ceil(measured) + 8, 44), 420)
        let contentHeight = textHeight + 10 + 10 + 32 + 12
        var frame = panel.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.width, height: contentHeight))

        let reference = anchor ?? NSPoint(x: panel.frame.midX, y: panel.frame.maxY)
        let screen = NSScreen.screens.first { $0.frame.contains(reference) } ?? NSScreen.main
        if let anchor {
            frame.origin = NSPoint(x: anchor.x - 24, y: anchor.y - frame.height - 10)
            if let visible = screen?.visibleFrame, frame.minY < visible.minY {
                frame.origin.y = anchor.y + 10
            }
        } else {
            frame.size.width = panel.frame.width
            frame.origin = NSPoint(x: panel.frame.minX, y: panel.frame.maxY - frame.height)
        }
        if let visible = screen?.visibleFrame {
            frame.size.height = min(frame.height, visible.height)
            frame.origin.x = min(max(frame.minX, visible.minX + 8), visible.maxX - frame.width - 8)
            frame.origin.y = min(max(frame.minY, visible.minY + 8), visible.maxY - frame.height)
        }
        panel.setFrame(frame, display: true)
    }
}
