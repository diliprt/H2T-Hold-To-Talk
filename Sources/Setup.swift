import Cocoa
import AVFoundation

/// First-run setup.
///
/// Everything in this window is something only the user can allow, and each one
/// fails silently in its own way: without Accessibility the keyboard trigger is
/// created but never fed, without the microphone the engine starts and hears
/// nothing, and until its folder is trusted Claude Code waits on a hidden screen.
///
/// So: state every requirement up front, show live whether it is met, and put the
/// button that fixes it next to the thing that is wrong.
final class SetupWindow: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    private var refresh: Timer?
    private var rows: [Row] = []
    private let footer = NSTextField(labelWithString: "")

    private let claude: ClaudeVoiceSTTClient
    private var ticks = 0

    init(claude: ClaudeVoiceSTTClient) {
        self.claude = claude
        super.init()
    }

    /// Called when every requirement is satisfied.
    var onReady: () -> Void = {}

    // MARK: Requirements

    private enum Requirement: CaseIterable {
        case microphone
        case accessibility
        case claude
        case globeKey

        var title: String {
            switch self {
            case .microphone:    return "Microphone"
            case .accessibility: return "Accessibility"
            case .claude:        return "Claude Code"
            case .globeKey:      return "Globe key"
            }
        }

        func detail(_ claude: ClaudeVoiceSTTClient.SetupState) -> String {
            switch self {
            case .microphone:
                return "So H2T can hear you."
            case .accessibility:
                return "So the trigger key works, and so H2T can type into other apps."
            case .claude:
                switch claude {
                case .checking:      return "Starting Claude Code…"
                case .needsInstall:  return "Install Claude Code, which turns your speech into text."
                case .needsSignIn:   return "Sign in to Claude Code. This opens Terminal."
                case .needsApproval: return "Let Claude Code run in a private folder that only H2T uses."
                case .failed:        return "Claude Code didn't start. Open it in Terminal and answer what it asks."
                case .ready:         return "Ready."
                }
            case .globeKey:
                return "So holding 🌐 starts dictation and doesn't open the emoji picker."
            }
        }

        func actionTitle(_ claude: ClaudeVoiceSTTClient.SetupState) -> String? {
            switch self {
            case .microphone:    return "Allow"
            case .accessibility: return "Open Settings"
            case .claude:
                switch claude {
                case .checking, .ready: return nil
                case .needsInstall:     return "Get Claude Code"
                case .needsSignIn:      return "Sign In"
                case .needsApproval:    return "Allow"
                case .failed:           return "Open Terminal"
                }
            case .globeKey: return "Allow"
            }
        }

        func isSatisfied(_ claude: ClaudeVoiceSTTClient.SetupState) -> Bool {
            switch self {
            case .microphone:
                return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            case .accessibility:
                return AXIsProcessTrusted()
            case .claude:
                return claude == .ready
            case .globeKey:
                return !Defaults.enabledTriggers.contains(.fnGlobe) || GlobeKey.isQuiet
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
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        window.title = "Set up H2T"
        window.isReleasedWhenClosed = false
        window.delegate = self
        // H2T has no Dock icon, so once this window falls behind another app
        // there is no easy way back to it. update() lowers it when all is done.
        window.level = .floating
        window.center()
        window.contentView = buildContent()
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        update()
        refresh = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Installing or signing in happens elsewhere, so keep looking.
            self.ticks += 1
            if self.ticks % 5 == 0, self.claude.setupState != .ready {
                self.claude.prepare(language: UserDefaults.standard.string(forKey: Defaults.language) ?? "en")
            }
            self.update()
        }
    }

    func windowWillClose(_ notification: Notification) {
        refresh?.invalidate()
        refresh = nil
    }

    private func buildContent() -> NSView {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 400))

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
                    DispatchQueue.main.async {
                        self.update()
                        self.bringToFront()
                    }
                }
            } else {
                Inserter.openPrivacyPane("Privacy_Microphone")
                moveAside()
            }
        case .accessibility:
            Inserter.requestTrust()
            Inserter.openPrivacyPane("Privacy_Accessibility")
            moveAside()
        case .claude:
            switch claude.setupState {
            case .checking, .ready: break
            case .needsInstall:
                NSWorkspace.shared.open(URL(string: "https://code.claude.com/docs/en/setup")!)
            case .needsSignIn: openTerminal("auth login")
            case .needsApproval:
                UserDefaults.standard.set(true, forKey: Defaults.claudeFolderApproved)
                claude.approveWorkspace()
            case .failed: openTerminal("")
            }
            update()
        case .globeKey:
            GlobeKey.silence()
            update()
        }
    }

    /// macOS hands focus to the previous app when its permission question closes.
    private func bringToFront() {
        guard let window, window.isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Slides to the top right, so staying on top never covers System Settings.
    private func moveAside() {
        guard let window, let area = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        window.setFrameOrigin(NSPoint(x: area.maxX - window.frame.width - 16,
                                      y: area.maxY - window.frame.height - 16))
    }

    /// Opens Claude Code in Terminal, in H2T's own folder, so the user can
    /// answer it directly. A .command file needs no Automation permission.
    private func openTerminal(_ arguments: String) {
        guard let cli = CLIPathResolver.executableURL(for: .claude) else { return }
        func quoted(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let folder = ClaudeVoiceSTTClient.workspace
        let script = folder.appendingPathComponent("open-claude.command")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try "#!/bin/sh\ncd \(quoted(folder.path)) && exec \(quoted(cli.path)) \(arguments)\n"
                .write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            NSWorkspace.shared.open(script)
        } catch {
            Log.write("setup: couldn't open Terminal")
        }
    }

    private func update() {
        var allGood = true
        for row in rows {
            let satisfied = row.requirement.isSatisfied(claude.setupState)
            row.apply(satisfied: satisfied, claude: claude.setupState)
            if !satisfied { allGood = false }
        }

        window?.level = allGood ? .normal : .floating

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

            detail.font = .systemFont(ofSize: 12)
            detail.textColor = .secondaryLabelColor
            detail.maximumNumberOfLines = 2
            detail.translatesAutoresizingMaskIntoConstraints = false
            detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            button.bezelStyle = .rounded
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

        func apply(satisfied: Bool, claude: ClaudeVoiceSTTClient.SetupState) {
            let action = requirement.actionTitle(claude)
            button.title = action ?? ""
            mark.stringValue = satisfied ? "✓" : "○"
            mark.textColor = satisfied ? .systemGreen : .tertiaryLabelColor
            button.isHidden = satisfied || action == nil
            detail.stringValue = satisfied && requirement != .claude ? "Granted." : requirement.detail(claude)
        }
    }
}
