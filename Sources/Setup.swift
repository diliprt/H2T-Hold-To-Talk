import Cocoa
import AVFoundation

/// First-run setup.
///
/// Everything in this window is a system permission that only the user can grant,
/// and each one fails silently in its own way: without Accessibility the keyboard
/// trigger is created but never fed, and without the microphone the engine starts
/// and hears nothing. Provider sign-ins are handled separately when needed.
///
/// So: state every requirement up front, show live whether it is met, and put the
/// button that fixes it next to the thing that is wrong.
final class SetupWindow: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    private var refresh: Timer?
    private var rows: [Row] = []
    private let footer = NSTextField(labelWithString: "")

    /// Called when every requirement is satisfied.
    var onReady: () -> Void = {}

    // MARK: Requirements

    private enum Requirement: CaseIterable {
        case microphone
        case accessibility

        var title: String {
            switch self {
            case .microphone:    return "Microphone"
            case .accessibility: return "Accessibility"
            }
        }

        var detail: String {
            switch self {
            case .microphone:
                return "So H2T can hear you."
            case .accessibility:
                return "So the trigger key works, and so H2T can type into other apps."
            }
        }

        var actionTitle: String? {
            switch self {
            case .microphone:    return "Allow"
            case .accessibility: return "Open Settings"
            }
        }

        var isSatisfied: Bool {
            switch self {
            case .microphone:
                return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            case .accessibility:
                return AXIsProcessTrusted()
            }
        }
    }

    // MARK: Presentation

    func show() {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            update()
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 350),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        window.title = "Set up H2T"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.contentView = buildContent()
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        update()
        refresh = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.update()
        }
    }

    func windowWillClose(_ notification: Notification) {
        refresh?.invalidate()
        refresh = nil
    }

    private func buildContent() -> NSView {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 350))

        let title = NSTextField(labelWithString: "H2T")
        title.font = .systemFont(ofSize: 24, weight: .semibold)
        title.translatesAutoresizingMaskIntoConstraints = false

        let subtitle = NSTextField(labelWithString:
            "Speak anywhere. The text lands where you point.  ·  v\(Build.version)")
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor
        subtitle.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 18
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false

        for requirement in Requirement.allCases {
            let row = Row(requirement: requirement) { [weak self] in
                self?.perform(requirement)
            }
            rows.append(row)
            stack.addArrangedSubview(row.view)
            row.view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        footer.font = .systemFont(ofSize: 12)
        footer.textColor = .secondaryLabelColor
        footer.maximumNumberOfLines = 2
        footer.translatesAutoresizingMaskIntoConstraints = false

        [title, subtitle, stack, footer].forEach(root.addSubview)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 26),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),

            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),

            stack.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 26),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),

            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
        ])

        return root
    }

    // MARK: Behaviour

    private func perform(_ requirement: Requirement) {
        switch requirement {
        case .microphone:
            // notDetermined shows the system prompt; denied can only be undone in Settings.
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in
                    DispatchQueue.main.async { self.update() }
                }
            } else {
                Inserter.openPrivacyPane("Privacy_Microphone")
            }
        case .accessibility:
            Inserter.requestTrust()
            Inserter.openPrivacyPane("Privacy_Accessibility")
        }
    }

    private func update() {
        var allGood = true
        for row in rows {
            let satisfied = row.requirement.isSatisfied
            row.apply(satisfied: satisfied)
            if !satisfied { allGood = false }
        }

        let gesture = Defaults.triggerGesture
        if allGood {
            footer.stringValue = "You're set. \(gesture) to start talking, then click where you want the words."
            footer.textColor = .secondaryLabelColor
            onReady()
        } else {
            footer.stringValue = "H2T can't work until the items above are green. Nothing else is needed."
            footer.textColor = .secondaryLabelColor
        }
    }

    // MARK: Row

    private final class Row {
        let requirement: Requirement
        let view = NSView()

        private let mark = NSTextField(labelWithString: "○")
        private let title = NSTextField(labelWithString: "")
        private let detail = NSTextField(labelWithString: "")
        private let button = NSButton()
        private let action: () -> Void

        init(requirement: Requirement, action: @escaping () -> Void) {
            self.requirement = requirement
            self.action = action

            view.translatesAutoresizingMaskIntoConstraints = false

            mark.font = .systemFont(ofSize: 15, weight: .bold)
            mark.translatesAutoresizingMaskIntoConstraints = false

            title.stringValue = requirement.title
            title.font = .systemFont(ofSize: 13, weight: .semibold)
            title.translatesAutoresizingMaskIntoConstraints = false

            detail.stringValue = requirement.detail
            detail.font = .systemFont(ofSize: 12)
            detail.textColor = .secondaryLabelColor
            detail.maximumNumberOfLines = 2
            detail.translatesAutoresizingMaskIntoConstraints = false
            detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            button.bezelStyle = .rounded
            button.title = requirement.actionTitle ?? ""
            button.isHidden = (requirement.actionTitle == nil)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.target = self
            button.action = #selector(tapped)

            [mark, title, detail, button].forEach(view.addSubview)

            NSLayoutConstraint.activate([
                mark.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                mark.topAnchor.constraint(equalTo: view.topAnchor),
                mark.widthAnchor.constraint(equalToConstant: 18),

                title.leadingAnchor.constraint(equalTo: mark.trailingAnchor, constant: 8),
                title.topAnchor.constraint(equalTo: view.topAnchor),

                button.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                button.centerYAnchor.constraint(equalTo: title.centerYAnchor),
                button.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 10),

                detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
                detail.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
                detail.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        }

        @objc private func tapped() { action() }

        func apply(satisfied: Bool) {
            mark.stringValue = satisfied ? "✓" : "○"
            mark.textColor = satisfied ? .systemGreen : .tertiaryLabelColor
            button.isHidden = satisfied || requirement.actionTitle == nil
            if satisfied {
                detail.stringValue = "Granted."
            } else {
                detail.stringValue = requirement.detail
            }
        }
    }
}
