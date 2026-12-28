import Cocoa
import AVFoundation
import IOKit.hid
import Darwin
import OSLog

private let latencyLogger = Logger(subsystem: "io.github.diliprt.h2t", category: "Latency")

// MARK: - Settings

enum Build {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}

enum Defaults {
    static let language = "language"
    static let history = "history"
    static let cornerButton = "cornerButton"
    static let insertAtEnd = "insertAtEnd"
    static let clickToInsert = "clickToInsert"
    static let trigger = "trigger"
    static let legacySingleTap = "singleTap"
    static let triggerBehavior = "triggerBehavior"
    static let didShowSetup = "didShowSetup"
    /// The user let H2T answer Claude Code's folder-trust question.
    static let claudeFolderApproved = "claudeFolderApproved"
    static let stopPhrase = "stopPhrase"
    static let pauseSeconds = "pauseSeconds"
    static let legacyPolish = "polish"
    static let refinementMode = "refinementMode"
    static let lastRefinementMode = "lastRefinementMode"
    static let refinementProvider = "refinementProvider"
    static let parallelCleanupEnabled = "parallelCleanupEnabled"
    /// Off unless switched on: paste the words as spoken, then swap in the cleaned text.
    static let pasteFirst = "pasteFirstEnabled"
    /// Per-app record for pasting first (see SwapTrust).
    static let pasteFirstApps = "pasteFirstApps"
    /// Off unless switched on: a trackpad tap when recording starts and stops.
    static let haptics = "hapticsEnabled"
    static let transcriptionProvider = "transcriptionProvider"
    static let readySound = "readySound"
    static let triggerCleanupModels = "triggerCleanupModels"
    static let enabledTriggersKey = "enabledTriggers"
    static let servicesVersion = "servicesVersion"

    static func register() {
        let hadRefinementMode = UserDefaults.standard.object(forKey: refinementMode) != nil
        let existingRefinementMode = RefinementMode(
            rawValue: UserDefaults.standard.string(forKey: refinementMode) ?? "")
        let legacyCleanupWasEnabled = UserDefaults.standard.bool(forKey: legacyPolish)
        let hadTriggerBehavior = UserDefaults.standard.object(forKey: triggerBehavior) != nil
        let hadTranscriptionProvider = UserDefaults.standard.object(forKey: transcriptionProvider) != nil
        let legacySingleTapValue = UserDefaults.standard.object(forKey: legacySingleTap) as? Bool
        UserDefaults.standard.register(defaults: [
            language: "en",
            cornerButton: true,
            insertAtEnd: true,
            clickToInsert: true,
            trigger: Trigger.control.rawValue,
            legacySingleTap: true,
            triggerBehavior: TriggerBehavior.holdToTalk.rawValue,
            stopPhrase: true,
            pauseSeconds: 3.0,
            legacyPolish: false,
            refinementMode: RefinementMode.clean.rawValue,
            lastRefinementMode: RefinementMode.clean.rawValue,
            refinementProvider: RefinementProvider.claude.rawValue,
            parallelCleanupEnabled: true,
            transcriptionProvider: TranscriptionProvider.claude.rawValue,
            readySound: ReadySound.tink.rawValue,
        ])
        if !hadRefinementMode, legacyCleanupWasEnabled {
            UserDefaults.standard.set(RefinementMode.clean.rawValue, forKey: refinementMode)
        }
        if let existingRefinementMode, existingRefinementMode.usesCLI {
            UserDefaults.standard.set(existingRefinementMode.rawValue, forKey: lastRefinementMode)
        }
        if !hadTriggerBehavior {
            let migrated = legacySingleTapValue.map {
                $0 ? TriggerBehavior.singleTap : .doubleTap
            } ?? .holdToTalk
            UserDefaults.standard.set(migrated.rawValue, forKey: triggerBehavior)
        }
        if !hadTranscriptionProvider {
            UserDefaults.standard.set(TranscriptionProvider.claude.rawValue, forKey: transcriptionProvider)
        }
        // Several trigger keys can now be on at once; start from the single
        // key chosen before.
        if UserDefaults.standard.object(forKey: enabledTriggersKey) == nil {
            UserDefaults.standard.set([currentTrigger.rawValue], forKey: enabledTriggersKey)
        }
    }

    static func bool(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }

    /// Seconds of silence that end a dictation. 0 turns it off.
    static var pause: TimeInterval {
        UserDefaults.standard.double(forKey: pauseSeconds)
    }

    static var currentTrigger: Trigger {
        Trigger(rawValue: UserDefaults.standard.string(forKey: trigger) ?? "") ?? .rightCommand
    }

    /// Claude cleanup model chosen for a trigger key; Haiku unless set.
    static func cleanupModel(for trigger: Trigger) -> CleanupModel {
        let map = UserDefaults.standard.dictionary(forKey: triggerCleanupModels) as? [String: String] ?? [:]
        return CleanupModel(rawValue: map[trigger.rawValue] ?? "") ?? .haiku
    }

    static func setCleanupModel(_ model: CleanupModel, for trigger: Trigger) {
        var map = UserDefaults.standard.dictionary(forKey: triggerCleanupModels) as? [String: String] ?? [:]
        map[trigger.rawValue] = model.rawValue
        UserDefaults.standard.set(map, forKey: triggerCleanupModels)
    }

    /// Enabled trigger keys in menu order; never empty.
    static var enabledTriggers: [Trigger] {
        let raw = Set(UserDefaults.standard.stringArray(forKey: enabledTriggersKey) ?? [])
        let enabled = Trigger.allCases.filter { raw.contains($0.rawValue) }
        return enabled.isEmpty ? [currentTrigger] : enabled
    }

    static func setTrigger(_ trigger: Trigger, enabled: Bool) {
        var keys = Set(enabledTriggers.map(\.rawValue))
        if enabled { keys.insert(trigger.rawValue) } else { keys.remove(trigger.rawValue) }
        UserDefaults.standard.set(Trigger.allCases.map(\.rawValue).filter(keys.contains),
                                  forKey: enabledTriggersKey)
    }

    /// The key whose settings apply when dictation starts without one (pill, menu).
    static var primaryTrigger: Trigger { enabledTriggers.first ?? currentTrigger }

    static var triggerGesture: String {
        Trigger.gesture(for: enabledTriggers, behavior: currentTriggerBehavior)
    }

    static var currentTriggerBehavior: TriggerBehavior {
        TriggerBehavior(rawValue: UserDefaults.standard.string(forKey: triggerBehavior) ?? "") ?? .holdToTalk
    }

    static var currentRefinementMode: RefinementMode {
        RefinementMode(rawValue: UserDefaults.standard.string(forKey: refinementMode) ?? "") ?? .raw
    }

    static var currentRefinementProvider: RefinementProvider {
        RefinementProvider(rawValue: UserDefaults.standard.string(forKey: refinementProvider) ?? "") ?? .claude
    }

    static var lastActiveRefinementMode: RefinementMode {
        let stored = RefinementMode(
            rawValue: UserDefaults.standard.string(forKey: lastRefinementMode) ?? "")
        guard let stored, stored.usesCLI else { return .clean }
        return stored
    }

    static var currentTranscriptionProvider: TranscriptionProvider {
        TranscriptionProvider(rawValue: UserDefaults.standard.string(forKey: transcriptionProvider) ?? "") ?? .claude
    }

    static func flip(_ key: String) { UserDefaults.standard.set(!bool(key), forKey: key) }
}

// MARK: - App

final class H2TApp: NSObject, NSApplicationDelegate {

    private enum StopReason {
        case hotkey     // trigger key or the pill — focus has not moved
        case click      // you clicked into the target — give focus a beat to settle
        case voice      // you said "that's it" — focus has not moved either
    }

    private let hotkey = DoubleTapRightCommand()
    private let recorder = Recorder()
    /// Loudness for the planet pop-up. Runs only with that style, during a dictation.
    private let levelMeter = VoiceLevelMeter()
    private var previewLevelTimer: Timer?
    private var lastHapticResult = ""
    private let hud = HUD()
    private let claudeVoice = ClaudeVoiceSTTClient()
    private let vocabularyMenu = VocabularyMenu()
    private let editWatcher = PostInsertEditWatcher()
    private let vocabularyMaintenance = VocabularyMaintenance()
    private let readySoundPlayer = ReadySoundPlayer()
    private lazy var textActions = TextActionService(hud: hud)
    private var sessionRawTranscript = ""
    private var refinementResult = "raw"
    private var livePreviewUpdates = 0
    private var firstLivePreviewLatency: TimeInterval?
    private var activeTranscriptionProvider: TranscriptionProvider?

    private var statusItem: NSStatusItem!
    private var isRecording = false
    private var isStartingCapture = false
    private var isFinalising = false
    private var refinementTask: RefinementTask?
    private let parallelCleanup = ParallelCleanup()
    private var sessionUsesParallelCleanup = false
    private var sessionUsesPasteFirst = false
    /// The dictation whose words are pasted and whose cleaned text is on its way.
    private var tidyJob: TidyJob?
    private let tidyGate = TidyGate()
    private var stopReason: StopReason = .hotkey
    /// App in front when dictation started; a different one at delivery means
    /// something popped up, so the transcript is also left on the clipboard.
    private var sessionFrontmostPID: pid_t?
    private lazy var pasteLastHotKey = GlobalHotKey(id: 1) { [weak self] in self?.pasteLastDictation() }
    private lazy var refineHotKey = GlobalHotKey(id: 2) { [weak self] in
        self?.textActions.refineFromShortcut(waitForKeysUp: true)
    }
    private let shortcutRecorder = ShortcutRecorder()
    /// The recorded refine combo is set but another app already owns it.
    private var refineKeyTaken = false
    private var didRunVoiceCommand = false
    private var finaliseStartedAt: Date?
    private var transcriptionCompletedAt: Date?
    private var refinementStartedAt: Date?
    private var refinementCompletedAt: Date?
    private var completedRefinementMode: RefinementMode = .raw
    private var completedRefinementProvider: RefinementProvider?
    private var pendingVoiceStop: DispatchWorkItem?
    private var lastStopCandidate: String?
    private var pendingPauseStop: DispatchWorkItem?
    private var lastPauseCandidate: String?
    private var capturedSelection: Inserter.Selection?
    private var startedAt: Date?
    // Watchdog for a voice session that shows REC but hears nothing.
    private var speechHeardAt: Date?
    private var loudBuffers = 0
    private var sawLiveWords = false
    /// A press this short cannot hold a word: the ready cue alone takes 0.12 s.
    private static let accidentalPress: TimeInterval = 0.35
    private var captureRequestedAt: Date?
    private var captureStartLatency: TimeInterval = 0
    private var sessionGeneration = 0
    private var sessionRefinementMode: RefinementMode = .raw
    private var sessionRefinementProvider: RefinementProvider = .codex
    private var sessionTrigger: Trigger = .rightCommand
    private var sessionCleanupModel: CleanupModel = .haiku

    private var silenceTimer: Timer?
    private var maxDurationTimer: Timer?
    private var tickTimer: Timer?
    private var trustTimer: Timer?
    private var isTrusted = false

    /// H2T_SELFTEST=<file.pcm> replaces the microphone with a 16 kHz mono PCM16
    /// file, so the socket → transcript → insert path can be verified headlessly.
    private let selfTestPath = ProcessInfo.processInfo.environment["H2T_SELFTEST"]
    private var selfTestTimer: Timer?
    private lazy var setup = SetupWindow(claude: claudeVoice)

    /// Grok STT's own list, plus Chinese.
    ///
    /// Chinese is absent from the language table inside the grok CLI, but the
    /// service transcribes it correctly — verified against the live endpoint with
    /// `language=zh`, with the parameter omitted, and even with `language=en`.
    /// The underlying model is evidently multilingual and that table is a UI
    /// subset, so leaving Chinese out would have been an artificial limit.
    private let languages: [(String, String)] = [
        ("Auto-detect", "auto"),
        ("English", "en"),
        ("Arabic", "ar"), ("Chinese", "zh"), ("Czech", "cs"), ("Danish", "da"),
        ("Dutch", "nl"), ("Filipino", "fil"), ("French", "fr"), ("German", "de"),
        ("Hindi", "hi"), ("Indonesian", "id"), ("Italian", "it"), ("Japanese", "ja"),
        ("Korean", "ko"), ("Macedonian", "mk"), ("Malay", "ms"), ("Persian", "fa"),
        ("Polish", "pl"), ("Portuguese", "pt"), ("Romanian", "ro"), ("Russian", "ru"),
        ("Spanish", "es"), ("Swedish", "sv"), ("Thai", "th"), ("Turkish", "tr"),
        ("Vietnamese", "vi"),
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        Defaults.register()
        NSApp.setActivationPolicy(.accessory)
        if let swapTest = ProcessInfo.processInfo.environment["H2T_SWAPTEST"] {
            runSwapSelfTest(swapTest)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["H2T_PLANETTEST"] {
            runPlanetSelfTest(folder: folder)
            return
        }
        levelMeter.onLevel = { [weak self] level in
            guard let self else { return }
            self.hud.update(level: level)
            guard self.isRecording, self.speechHeardAt == nil else { return }
            // Loud buffers in a row: three separate clicks or coughs are not speech.
            guard level >= VoiceWatchdog.speechLevel else { self.loudBuffers = 0; return }
            self.loudBuffers += 1
            if self.loudBuffers >= VoiceWatchdog.speechBuffers { self.speechHeardAt = Date() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // Sound and the network take a moment to settle after the lid opens.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.claudeVoice.noteSystemWake() }
        }
        buildStatusItem()
        registerPasteLast()
        textActions.isDictating = { [weak self] in
            guard let self else { return false }
            return self.isRecording || self.isStartingCapture || self.isFinalising
        }
        textActions.onRunningChanged = { [weak self] running in self?.hotkey.watchForCancel(running) }
        textActions.onResult = { [weak self] in self?.remember($0) }
        NSApp.servicesProvider = textActions
        // A new build may change the right-click entries; have macOS re-read them.
        if UserDefaults.standard.string(forKey: Defaults.servicesVersion) != Build.version {
            NSUpdateDynamicServices()
            UserDefaults.standard.set(Build.version, forKey: Defaults.servicesVersion)
        }
        CLIRefiner.onTimingEvent = { Log.write($0) }
        claudeVoice.onTimingEvent = { Log.write($0) }
        claudeVoice.mayTrustWorkspace = Defaults.bool(Defaults.claudeFolderApproved)
        claudeVoice.onSetupStateChange = { [weak self] state in
            Log.write("claude_voice setup=\(state)")
            if state == .needsApproval || state == .needsSignIn || state == .needsInstall { self?.setup.show() }
        }
        parallelCleanup.onEvent = { Log.write($0) }
        vocabularyMenu.onDisableEditLearning = { [weak self] in self?.editWatcher.cancel() }
        vocabularyMaintenance.onEvent = { Log.write($0) }
        vocabularyMenu.onDisableAutomaticReview = { [weak self] in self?.vocabularyMaintenance.cancel() }
        vocabularyMenu.onReviewNow = { [weak self] in
            guard let self, !self.isRecording, !self.isStartingCapture, !self.isFinalising else { return }
            self.scheduleDictionaryReview(force: true)
        }
        DispatchQueue.global(qos: .utility).async {
            do {
                let count = try VocabularyStore.shared.prepareAutomaticLearning()
                Log.write("dictionary: automatic learning ready activated=\(count)")
            } catch { Log.write("dictionary: automatic learning migration failed; existing file preserved") }
        }

        hud.onClick = { [weak self] in
            guard let self else { return }
            // Without Accessibility the keyboard trigger is dead and only this pill
            // works — which reads as "the shortcut is broken". Make the pill the
            // route to fixing it rather than a dead end.
            guard Inserter.isTrusted else {
                self.setup.show()
                return
            }
            self.toggle()
        }
        hud.showsIdlePill = Defaults.bool(Defaults.cornerButton)
        hud.install()

        hotkey.triggers = Set(Defaults.enabledTriggers)
        applyTriggerBehavior()
        hotkey.onTrigger = { [weak self] trigger in self?.toggleSession(trigger: trigger) }
        hotkey.onHoldStart = { [weak self] trigger in self?.startHoldToTalk(trigger) }
        hotkey.onHoldEnd = { [weak self] trigger in self?.finishHoldToTalk(trigger) }
        hotkey.onHoldCancel = { [weak self] trigger in self?.cancelHoldToTalk(trigger) }
        hotkey.onClickAnywhere = { [weak self] point in self?.handleClickAnywhere(at: point) }
        hotkey.onRefineButton = { [weak self] in self?.textActions.refineFromShortcut(waitForKeysUp: false) }
        applyRefineShortcuts()
        hotkey.onCancel = { [weak self] in
            guard let self else { return }
            // A right-click action still working closes its pop-up instead.
            if self.textActions.cancel() { return }
            self.cancelSession()
        }

        isTrusted = Inserter.isTrusted
        let inputMonitoring = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        Log.write("launch — H2T \(Build.version) — AXIsProcessTrusted=\(isTrusted) inputMonitoring=\(inputMonitoring.rawValue) "
            + "trigger=\(Defaults.triggerGesture) "
            + "models=\(Defaults.enabledTriggers.map { "\($0.rawValue):\(Defaults.cleanupModel(for: $0).rawValue)" }.joined(separator: ",")) "
            + "parallelCleanup=\(Defaults.bool(Defaults.parallelCleanupEnabled)) "
            + "pasteFirst=\(Defaults.bool(Defaults.pasteFirst)) "
            + "popup=\(PopupStyle.current.rawValue) haptics=\(Defaults.bool(Defaults.haptics)) "
            + "bundle=\(Bundle.main.bundlePath)")

        hotkey.onFirstEvent = { Log.write("event tap is LIVE — first event delivered") }
        hotkey.start()

        if Defaults.currentTranscriptionProvider == .claude {
            let language = UserDefaults.standard.string(forKey: Defaults.language) ?? "en"
            claudeVoice.prepare(language: language)
        }
        prepareCleanupWorkers()

        hud.setNeedsPermission(!isTrusted)

        if !isTrusted {
            // macOS happily creates a keyboard tap without Accessibility and then
            // never delivers an event to it — so tap creation succeeding proves
            // nothing. Ask, then watch for the grant and re-arm.
            Inserter.requestTrust()
            hud.apply(.notice("Turn on H2T in Privacy & Security ▸ Accessibility"))
            hud.collapse(after: 6)
        }

        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.applyTriggerBehavior()
            let now = Inserter.isTrusted
            guard now != self.isTrusted else { return }
            self.isTrusted = now
            self.hud.setNeedsPermission(!now)
            Log.write("Accessibility trust changed → \(now); re-arming event tap")
            self.hotkey.stop()
            self.hotkey.start()
            if now {
                self.hud.apply(.notice("Accessibility granted — \(Defaults.triggerGesture) is live"))
                self.hud.collapse(after: 2.5)
            }
        }
        refreshIcon()

        if selfTestPath != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.toggle() }
        } else {
            let firstRun = !Defaults.bool(Defaults.didShowSetup)
            let missingSomething = !Inserter.isTrusted
                || AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
            if firstRun || missingSomething {
                UserDefaults.standard.set(true, forKey: Defaults.didShowSetup)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    self?.setup.show()
                }
            }
        }
    }

    private func applyTriggerBehavior() {
        let behavior = Defaults.currentTriggerBehavior
        guard hotkey.behavior != behavior else { return }
        hotkey.behavior = behavior
        Log.write("trigger behavior is \(behavior.rawValue)")
    }

    // MARK: Status item

    private func buildStatusItem() {
        // A variable-length item can be squeezed out entirely on crowded menu
        // bars, especially on displays with a camera housing. H2T only needs
        // one glyph, so reserve the smallest standard square explicitly.
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.isVisible = true
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.image = NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "H2T")
        button.image?.isTemplate = true
        if button.image == nil { button.title = "Q" }
        button.target = self
        button.action = #selector(statusItemClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        refreshTooltip()
    }

    /// Any click on the menu-bar icon opens the menu. Dictation starts only from
    /// the trigger key, so a stray click can't open the microphone.
    @objc private func statusItemClicked() {
        showMenu()
    }

    private func refreshTooltip() {
        statusItem?.button?.toolTip = "H2T — \(Defaults.triggerGesture)"
    }

    private func refreshIcon() {
        guard let button = statusItem?.button else { return }
        let active = isRecording || isFinalising
        let name = active ? "waveform.circle.fill" : "waveform.circle"
        button.image = NSImage(systemSymbolName: name, accessibilityDescription: "H2T")
        button.image?.isTemplate = !active
        button.contentTintColor = isRecording ? .systemRed : (isFinalising ? .systemOrange : nil)
    }

    private func showMenu(atPointer: Bool = false) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let versionItem = NSMenuItem(title: "H2T \(Build.version)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)

        let header = NSMenuItem(
            title: "Transcription · \(Defaults.currentTranscriptionProvider.title)",
            action: nil,
            keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let toggleTitle = isRecording ? "Stop dictation" : (isFinalising ? "Finishing dictation…" : "Start dictation")
        let toggleItem = NSMenuItem(title: toggleTitle,
                                    action: #selector(toggle), keyEquivalent: "")
        toggleItem.target = self
        toggleItem.isEnabled = !isFinalising
        menu.addItem(toggleItem)

        let hint = NSMenuItem(title: "\(Defaults.triggerGesture) anywhere",
                              action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())

        let history = UserDefaults.standard.stringArray(forKey: Defaults.history) ?? []
        if !history.isEmpty {
            let recent = NSMenu()
            let pasteHint = NSMenuItem(title: "⌃⌥V pastes the latest anywhere", action: nil, keyEquivalent: "")
            pasteHint.isEnabled = false
            recent.addItem(pasteHint)
            recent.addItem(.separator())
            for (index, entry) in history.prefix(8).enumerated() {
                let title = entry.count > 60 ? String(entry.prefix(60)) + "…" : entry
                let item = NSMenuItem(title: title, action: #selector(copyHistory(_:)), keyEquivalent: "")
                item.target = self
                item.tag = index
                recent.addItem(item)
            }
            let recentItem = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
            menu.addItem(recentItem)
            menu.setSubmenu(recent, for: recentItem)
            menu.addItem(.separator())
        }

        let refineItem = NSMenuItem(title: "Refine Text", action: nil, keyEquivalent: "")
        menu.addItem(refineItem)
        menu.setSubmenu(refineMenu(), for: refineItem)
        menu.addItem(.separator())

        addToggle(to: menu, title: "Click anywhere to insert", key: Defaults.clickToInsert,
                  action: #selector(toggleClickToInsert))
        addToggle(to: menu, title: "Insert at end of field", key: Defaults.insertAtEnd,
                  action: #selector(toggleInsertAtEnd))

        let transcriptionMenu = NSMenu()
        transcriptionMenu.autoenablesItems = false
        for provider in TranscriptionProvider.allCases {
            let suffix = provider.menuSuffix.map { " · \($0)" } ?? ""
            let item = NSMenuItem(
                title: provider.title + suffix,
                action: #selector(setTranscriptionProvider(_:)),
                keyEquivalent: "")
            item.target = self
            item.representedObject = provider.rawValue
            item.state = provider == Defaults.currentTranscriptionProvider ? .on : .off
            item.isEnabled = provider.supportsTranscription
                && CLIPathResolver.executableURL(for: provider) != nil
            transcriptionMenu.addItem(item)
        }
        let transcriptionItem = NSMenuItem(
            title: "Transcription engine · \(Defaults.currentTranscriptionProvider.title)",
            action: nil,
            keyEquivalent: "")
        menu.addItem(transcriptionItem)
        menu.setSubmenu(transcriptionMenu, for: transcriptionItem)

        let modeMenu = NSMenu()
        modeMenu.autoenablesItems = false
        for mode in RefinementMode.allCases where mode.usesCLI {
            let item = NSMenuItem(title: mode.title, action: #selector(setRefinementMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = mode == Defaults.currentRefinementMode ? .on : .off
            modeMenu.addItem(item)
        }
        let activeMode = Defaults.currentRefinementMode
        let modeTitle = activeMode.usesCLI ? activeMode.title : "Off"
        let modeItem = NSMenuItem(title: "Refinement style · \(modeTitle)",
                                  action: nil, keyEquivalent: "")
        menu.addItem(modeItem)
        menu.setSubmenu(modeMenu, for: modeItem)

        let providerMenu = NSMenu()
        providerMenu.autoenablesItems = false
        let offItem = NSMenuItem(
            title: "Off — use raw transcript (fastest)",
            action: #selector(disableRefinementEngine),
            keyEquivalent: "")
        offItem.target = self
        offItem.state = activeMode.usesCLI ? .off : .on
        providerMenu.addItem(offItem)
        providerMenu.addItem(.separator())
        for provider in RefinementProvider.allCases {
            let available = CLIRefiner.isAvailable(provider)
            let title = provider.menuTitle + (available ? "" : " · not installed")
            let item = NSMenuItem(title: title, action: #selector(setRefinementProvider(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = provider.rawValue
            item.state = activeMode.usesCLI && provider == Defaults.currentRefinementProvider ? .on : .off
            item.isEnabled = available
            providerMenu.addItem(item)
        }
        let providerTitle = activeMode.usesCLI ? Defaults.currentRefinementProvider.title : "Off"
        let providerItem = NSMenuItem(title: "Refinement engine · \(providerTitle)",
                                      action: nil, keyEquivalent: "")
        menu.addItem(providerItem)
        menu.setSubmenu(providerMenu, for: providerItem)
        addToggle(to: menu, title: "Parallel cleanup", key: Defaults.parallelCleanupEnabled,
                  action: #selector(toggleParallelCleanup))
        menu.items.last?.toolTip = "Claude/Codex: up to four early drafts while you speak. Only an exact final-transcript match can be reused. Uses extra CLI subscription quota. Raw mode is unchanged."
        addToggle(to: menu, title: "Paste now, tidy after", key: Defaults.pasteFirst,
                  action: #selector(togglePasteFirst))
        menu.items.last?.toolTip = "Your words land as spoken, then the cleaned text replaces them. Each app waits for cleanup as usual until one dictation there shows a swap is safe. If you type or send before the swap, your words stay as spoken and ⌃⌥V pastes the cleaned text."
        menu.addItem(vocabularyMenu.makeItem())
        let sounds = NSMenu()
        sounds.autoenablesItems = false
        let selectedSound = ReadySound(rawValue: UserDefaults.standard.string(forKey: Defaults.readySound) ?? "") ?? .tink
        for sound in ReadySound.allCases {
            let item = NSMenuItem(title: sound.title, action: #selector(setReadySound(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sound.rawValue
            item.state = selectedSound == sound ? .on : .off
            sounds.addItem(item)
        }
        let soundItem = NSMenuItem(title: "Ready-to-speak sound · \(selectedSound.title)", action: nil, keyEquivalent: "")
        soundItem.toolTip = "Choose a sound to preview it while idle. Plays once when the recording path is ready; Off disables it."
        soundItem.submenu = sounds
        menu.addItem(soundItem)

        let appearanceMenu = NSMenu()
        appearanceMenu.autoenablesItems = false
        let previewItem = NSMenuItem(title: "Preview glass dictation pop-up", action: #selector(previewHUD), keyEquivalent: "")
        previewItem.target = self
        previewItem.isEnabled = !isRecording && !isStartingCapture && !isFinalising
        appearanceMenu.addItem(previewItem)
        let styleMenu = NSMenu()
        styleMenu.autoenablesItems = false
        for style in PopupStyle.allCases {
            let item = NSMenuItem(title: style.title, action: #selector(setPopupStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = PopupStyle.current == style ? .on : .off
            styleMenu.addItem(item)
        }
        let styleItem = NSMenuItem(title: "Pop-up style", action: nil, keyEquivalent: "")
        styleItem.submenu = styleMenu
        styleItem.toolTip = "Planet with moons: a small planet at the bottom of the screen instead of the transcript. Its moons go round faster the louder you speak. H2T then measures your voice's loudness itself; no audio is kept or sent."
        appearanceMenu.addItem(styleItem)
        let tintMenu = NSMenu()
        tintMenu.autoenablesItems = false
        for tint in PlanetTint.allCases {
            let item = NSMenuItem(title: tint.title, action: #selector(setPlanetTint(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tint.rawValue
            item.state = PlanetTint.current == tint ? .on : .off
            tintMenu.addItem(item)
        }
        let tintItem = NSMenuItem(title: "Planet colour", action: nil, keyEquivalent: "")
        tintItem.submenu = tintMenu
        appearanceMenu.addItem(tintItem)
        let positionMenu = NSMenu()
        positionMenu.autoenablesItems = false
        for position in PlanetPosition.allCases {
            let item = NSMenuItem(title: position.title, action: #selector(setPlanetPosition(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = position.rawValue
            item.state = PlanetPosition.current == position ? .on : .off
            positionMenu.addItem(item)
        }
        let positionItem = NSMenuItem(title: "Planet position", action: nil, keyEquivalent: "")
        positionItem.submenu = positionMenu
        appearanceMenu.addItem(positionItem)
        addToggle(to: appearanceMenu, title: "Haptic tap on start and stop", key: Defaults.haptics,
                  action: #selector(toggleHaptics))
        appearanceMenu.items.last?.toolTip = "A tap through the trackpad when recording starts and when it stops. A Mac has no haptics in the keyboard, so it is felt only while a finger rests on the trackpad."
        addToggle(to: appearanceMenu, title: "Show idle pill", key: Defaults.cornerButton,
                  action: #selector(toggleCornerButton))
        let backgroundMenu = NSMenu()
        backgroundMenu.autoenablesItems = false
        for background in PanelBackground.allCases {
            let item = NSMenuItem(title: background.title, action: #selector(setPanelBackground(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = background.rawValue
            item.state = PanelBackground.current == background ? .on : .off
            backgroundMenu.addItem(item)
        }
        let backgroundItem = NSMenuItem(title: "Panel background", action: nil, keyEquivalent: "")
        backgroundItem.submenu = backgroundMenu
        appearanceMenu.addItem(backgroundItem)
        let resetItem = NSMenuItem(title: "Reset panel position",
                                   action: #selector(resetPanelPosition), keyEquivalent: "")
        resetItem.target = self
        appearanceMenu.addItem(resetItem)
        let appearanceItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        menu.addItem(appearanceItem)
        menu.setSubmenu(appearanceMenu, for: appearanceItem)

        let triggerMenu = NSMenu()
        let enabledTriggers = Defaults.enabledTriggers
        let modelsApply = Defaults.currentRefinementProvider == .claude
        for option in Trigger.allCases {
            let enabled = enabledTriggers.contains(option)
            let model = Defaults.cleanupModel(for: option)
            let item = NSMenuItem(title: option.title + (enabled ? " · \(model.shortTitle)" : " · Off"),
                                  action: nil, keyEquivalent: "")
            item.state = enabled ? .on : .off
            let keyMenu = NSMenu()
            keyMenu.autoenablesItems = false
            let onItem = NSMenuItem(title: "On", action: #selector(toggleTriggerEnabled(_:)), keyEquivalent: "")
            onItem.target = self
            onItem.representedObject = option.rawValue
            onItem.state = enabled ? .on : .off
            keyMenu.addItem(onItem)
            keyMenu.addItem(.separator())
            for choice in CleanupModel.allCases {
                let modelItem = NSMenuItem(title: "Cleanup: \(choice.title)",
                                           action: #selector(setTriggerModel(_:)), keyEquivalent: "")
                modelItem.target = self
                modelItem.representedObject = "\(option.rawValue)|\(choice.rawValue)"
                modelItem.state = choice == model ? .on : .off
                modelItem.isEnabled = modelsApply
                if !modelsApply { modelItem.toolTip = "Applies when cleanup uses Claude." }
                keyMenu.addItem(modelItem)
            }
            if option == .f5 {
                item.toolTip = "F5 is the system Dictation key. It only reaches H2T if "
                    + "\"Use F1, F2 as standard function keys\" is on in Keyboard settings."
            }
            item.submenu = keyMenu
            triggerMenu.addItem(item)
        }
        let swapItem = NSMenuItem(title: "Swap models between the two keys",
                                  action: #selector(swapTriggerModels), keyEquivalent: "")
        swapItem.target = self
        swapItem.isEnabled = modelsApply && enabledTriggers.count == 2
        if enabledTriggers.count != 2 { swapItem.toolTip = "Turn on exactly two keys to swap their models." }
        triggerMenu.addItem(swapItem)
        triggerMenu.addItem(.separator())
        for behavior in TriggerBehavior.allCases {
            let item = NSMenuItem(title: behavior.title,
                                  action: #selector(setTriggerBehavior(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = behavior.rawValue
            item.state = behavior == Defaults.currentTriggerBehavior ? .on : .off
            if behavior == .holdToTalk {
                item.toolTip = "Hold the trigger to record and release it to finish. "
                    + "A brief delay prevents normal keyboard shortcuts from starting dictation."
            }
            triggerMenu.addItem(item)
        }

        let triggerItem = NSMenuItem(title: "Trigger", action: nil, keyEquivalent: "")
        menu.addItem(triggerItem)
        menu.setSubmenu(triggerMenu, for: triggerItem)

        let languageMenu = NSMenu()
        let current = UserDefaults.standard.string(forKey: Defaults.language) ?? "en"
        for (index, entry) in languages.enumerated() {
            let item = NSMenuItem(title: entry.0, action: #selector(setLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.1
            item.state = (entry.1 == current) ? .on : .off
            languageMenu.addItem(item)
            if index == 1 { languageMenu.addItem(.separator()) }
        }
        let languageItem = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
        menu.addItem(languageItem)
        menu.setSubmenu(languageMenu, for: languageItem)

        let login = NSMenuItem(title: "Start at login", action: #selector(toggleLoginItem), keyEquivalent: "")
        login.target = self
        login.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())

        let setupItem = NSMenuItem(title: Inserter.isTrusted ? "Setup…" : "Finish setup…",
                                   action: #selector(openSetup), keyEquivalent: "")
        setupItem.target = self
        menu.addItem(setupItem)

        let quit = NSMenuItem(title: "Quit H2T", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        if atPointer {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } else {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        }
    }

    // Reopening through Spotlight provides settings access even behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DispatchQueue.main.async { [weak self] in self?.showMenu(atPointer: true) }
        return false
    }

    private func addToggle(to menu: NSMenu, title: String, key: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = Defaults.bool(key) ? .on : .off
        menu.addItem(item)
    }

    // MARK: Menu actions

    @objc private func previewHUD() {
        guard !isRecording, !isStartingCapture, !isFinalising else { return }
        hud.apply(.listening)
        hud.update(text: "Your words appear here as you speak. Clear text, a light glass surface, and no extra clicks.")
        hud.flashTarget("Preview · microphone off", for: 15)
        hud.collapse(after: 15)
        previewLevelTimer?.invalidate()
        previewLevelTimer = nil
        guard PopupStyle.current == .planet else { return }
        // No microphone in a preview, so a made-up voice moves the moons.
        let ends = Date().addingTimeInterval(15)
        previewLevelTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { [weak self] timer in
            guard let self, Date() < ends, !self.isRecording, !self.isStartingCapture, !self.isFinalising else {
                timer.invalidate()
                return
            }
            self.hud.update(level: Float.random(in: 0...1) < 0.22 ? 0 : Float.random(in: 0.25...1))
        }
    }

    @objc private func toggleHaptics() {
        Defaults.flip(Defaults.haptics)
        Log.write("haptics set to \(Defaults.bool(Defaults.haptics))")
        hapticTap()
    }

    /// A tap through the trackpad, if the switch is on. Felt only while a
    /// finger rests on it; harmless otherwise.
    private func hapticTap() {
        guard Defaults.bool(Defaults.haptics) else { return }
        // AppKit's own haptic call is ignored for an app that is not in front.
        let result = TrackpadHaptics.tap()
        if result != lastHapticResult {
            lastHapticResult = result
            Log.write("haptic tap=\(result)")
        }
    }

    @objc private func setPopupStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, PopupStyle(rawValue: raw) != nil else { return }
        UserDefaults.standard.set(raw, forKey: PopupStyle.key)
        Log.write("pop-up style set to \(raw)")
        if !isRecording && !isStartingCapture && !isFinalising { previewHUD() }
    }

    @objc private func setPlanetPosition(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, PlanetPosition(rawValue: raw) != nil else { return }
        UserDefaults.standard.set(raw, forKey: PlanetPosition.key)
        if PopupStyle.current == .planet, !isRecording, !isStartingCapture, !isFinalising { previewHUD() }
    }

    @objc private func setPlanetTint(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, PlanetTint(rawValue: raw) != nil else { return }
        UserDefaults.standard.set(raw, forKey: PlanetTint.key)
        if PopupStyle.current == .planet, !isRecording, !isStartingCapture, !isFinalising { previewHUD() }
    }

    /// H2T_PLANETTEST=<folder> shows the planet for a moment with a made-up
    /// voice and saves enlarged pictures of it there. No microphone, no CLI.
    private func runPlanetSelfTest(folder: String) {
        let orbit = hud.orbit
        let found = OrbitHUD.dockFrame().map { NSStringFromRect($0) } ?? "none"
        FileHandle.standardError.write(Data("PLANETTEST dock=\(found) planet=\(NSStringFromRect(OrbitHUD.placement())) position=\(PlanetPosition.current.rawValue) screen=\(NSStringFromRect((NSScreen.main ?? NSScreen.screens[0]).frame))\n".utf8))
        orbit.show(.listening)
        var ticks = 0
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
            ticks += 1
            orbit.setLevel(ticks % 7 == 0 ? 0 : 0.8)
            if ticks == 14 {
                let light = orbit.snapshot(to: folder + "/planet-light.png", dark: false)
                let dark = orbit.snapshot(to: folder + "/planet-dark.png", dark: true)
                FileHandle.standardError.write(Data("PLANETTEST listening light=\(light) dark=\(dark)\n".utf8))
                orbit.show(.tidying)
            }
            if ticks == 22 {
                let tidying = orbit.snapshot(to: folder + "/planet-tidying.png", dark: true)
                FileHandle.standardError.write(Data("PLANETTEST tidying=\(tidying)\n".utf8))
                orbit.dismiss(flourish: true)
            }
            if ticks == 25 {
                let leaving = orbit.snapshot(to: folder + "/planet-leaving.png", dark: true)
                FileHandle.standardError.write(Data("PLANETTEST leaving=\(leaving) showing=\(orbit.isShowing)\n".utf8))
            }
            if ticks == 32 {
                timer.invalidate()
                FileHandle.standardError.write(Data("PLANETTEST gone=\(!orbit.isShowing)\n".utf8))
                NSApp.terminate(nil)
            }
        }
    }

    @objc private func setReadySound(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let sound = ReadySound(rawValue: raw) else { return }
        UserDefaults.standard.set(sound.rawValue, forKey: Defaults.readySound)
        if !isRecording && !isStartingCapture && !isFinalising { readySoundPlayer.play(sound) }
        else if sound == .off { readySoundPlayer.stop() }
    }

    private func scheduleDictionaryReview(force: Bool = false) {
        guard Defaults.currentRefinementMode.usesCLI else {
            if force { hud.apply(.notice("Choose a refinement engine before reviewing the dictionary")); hud.collapse(after: 3) }
            return
        }
        vocabularyMaintenance.afterDelivery(provider: Defaults.currentRefinementProvider, isIdle: { [weak self] in
            guard let self else { return false }
            return !self.isRecording && !self.isStartingCapture && !self.isFinalising
        }, force: force)
    }

    /// Keeps a warm cleanup CLI for each model an enabled key uses, and stops
    /// the CLIs of a model no key uses any more.
    private func prepareCleanupWorkers() {
        let provider = Defaults.currentRefinementProvider
        let active = Defaults.currentRefinementMode.usesCLI
        let models: Set<CleanupModel> = provider == .claude
            ? Set(Defaults.enabledTriggers.map(Defaults.cleanupModel(for:))) : [.haiku]
        if provider == .claude {
            for model in CleanupModel.allCases where !active || !models.contains(model) {
                CLIRefiner.shutdown(model: model)
            }
        }
        guard active else { return }
        for model in models {
            CLIRefiner.prepare(provider, model: model)
            if Defaults.bool(Defaults.parallelCleanupEnabled), provider != .grok {
                CLIRefiner.prepare(provider, lane: .preview, model: model)
            }
        }
    }

    @objc private func toggleParallelCleanup() {
        Defaults.flip(Defaults.parallelCleanupEnabled)
        prepareCleanupWorkers()
        Log.write("parallel cleanup set to \(Defaults.bool(Defaults.parallelCleanupEnabled))")
        hud.apply(.notice(Defaults.bool(Defaults.parallelCleanupEnabled)
                          ? "Parallel cleanup on — applies to next dictation"
                          : "Parallel cleanup off — applies to next dictation"))
        hud.collapse(after: 3)
    }

    @objc private func togglePasteFirst() {
        Defaults.flip(Defaults.pasteFirst)
        // A fresh start either way: every app proves itself again.
        UserDefaults.standard.removeObject(forKey: Defaults.pasteFirstApps)
        let on = Defaults.bool(Defaults.pasteFirst)
        Log.write("paste now, tidy after set to \(on)")
        hud.apply(.notice(on ? "Paste now, tidy after on — starts in each app after one normal dictation there"
                             : "Paste now, tidy after off"))
        hud.collapse(after: 4)
    }

    @objc private func toggleInsertAtEnd()   { Defaults.flip(Defaults.insertAtEnd) }
    @objc private func toggleStopPhrase()    { Defaults.flip(Defaults.stopPhrase) }

    @objc private func setTranscriptionProvider(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let provider = TranscriptionProvider(rawValue: raw),
              provider.supportsTranscription,
              CLIPathResolver.executableURL(for: provider) != nil
        else { return }
        UserDefaults.standard.set(provider.rawValue, forKey: Defaults.transcriptionProvider)
        Log.write("transcription provider set to \(provider.rawValue)")
        if provider == .claude {
            claudeVoice.prepare(language: UserDefaults.standard.string(forKey: Defaults.language) ?? "en")
        }
        hud.apply(.notice("Transcription engine: \(provider.title)"))
        hud.collapse(after: 3)
    }

    @objc private func setRefinementMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = RefinementMode(rawValue: raw) else { return }
        UserDefaults.standard.set(mode.rawValue, forKey: Defaults.refinementMode)
        if mode.usesCLI {
            UserDefaults.standard.set(mode.rawValue, forKey: Defaults.lastRefinementMode)
            prepareCleanupWorkers()
        }
        Log.write("refinement mode set to \(mode.rawValue)")
        hud.apply(.notice(mode == .raw ? "Raw transcript — no cleanup" : "Refinement mode: \(mode.title)"))
        hud.collapse(after: 3)
    }

    @objc private func disableRefinementEngine() {
        let current = Defaults.currentRefinementMode
        if current.usesCLI {
            UserDefaults.standard.set(current.rawValue, forKey: Defaults.lastRefinementMode)
        }
        UserDefaults.standard.set(RefinementMode.raw.rawValue, forKey: Defaults.refinementMode)
        Log.write("refinement engine disabled")
        hud.apply(.notice("Refinement off — raw transcript is the fastest path"))
        hud.collapse(after: 3)
    }

    @objc private func setRefinementProvider(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let provider = RefinementProvider(rawValue: raw) else { return }
        UserDefaults.standard.set(provider.rawValue, forKey: Defaults.refinementProvider)
        if !Defaults.currentRefinementMode.usesCLI {
            UserDefaults.standard.set(
                Defaults.lastActiveRefinementMode.rawValue,
                forKey: Defaults.refinementMode)
        }
        Log.write("refinement provider set to \(provider.rawValue)")
        prepareCleanupWorkers()
        hud.apply(.notice("Refinement engine: \(provider.menuTitle)"))
        hud.collapse(after: 3)
    }

    @objc private func setPause(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? Double else { return }
        UserDefaults.standard.set(seconds, forKey: Defaults.pauseSeconds)
        Log.write("pause-to-finish set to \(seconds)s")
        hud.apply(.notice(seconds == 0
            ? "Won't finish on its own — stop it yourself"
            : "Finishes after \(seconds == 1.5 ? "1.5" : String(Int(seconds))) seconds of silence"))
        hud.collapse(after: 2.5)
    }
    @objc private func toggleClickToInsert() { Defaults.flip(Defaults.clickToInsert) }

    // MARK: Refine shortcut

    private func registerPasteLast() {
        let registered = pasteLastHotKey.register(.pasteLast)
        Log.write("paste-last hot key ⌃⌥V \(registered ? "registered" : "unavailable")")
    }

    private func applyRefineShortcuts() {
        if let combo = RefineShortcut.keyCombo() {
            refineKeyTaken = !refineHotKey.register(combo)
            Log.write("refine shortcut \(combo.display) \(refineKeyTaken ? "unavailable — another app owns it" : "registered")")
        } else {
            refineHotKey.unregister()
            refineKeyTaken = false
        }
        hotkey.refineMouseButton = RefineShortcut.mouseButton()
    }

    private func refineMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func item(_ title: String, _ action: Selector?) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = action != nil
            menu.addItem(entry)
        }
        item("Refine Selection…", #selector(refineSelectionFromMenu))
        menu.addItem(.separator())

        let combo = RefineShortcut.keyCombo()
        item("Keyboard: " + (combo.map { $0.display + (refineKeyTaken ? " (taken by another app)" : "") } ?? "Off"), nil)
        item("Change Keyboard Shortcut…", #selector(changeRefineKey))
        if combo != nil { item("Turn Off Keyboard Shortcut", #selector(turnOffRefineKey)) }
        menu.addItem(.separator())

        let button = RefineShortcut.mouseButton()
        item("Mouse: " + (button.map(RefineShortcut.mouseButtonName) ?? "Off"), nil)
        item("Change Mouse Button…", #selector(changeRefineMouse))
        if button != nil { item("Turn Off Mouse Button", #selector(turnOffRefineMouse)) }
        menu.addItem(.separator())

        let skill = VoiceGuide.skillName
        let voiceFound = VoiceGuide.folder() != nil
        let voice = NSMenuItem(title: voiceFound ? "Write in My Voice (\(skill))" : "Write in My Voice (\(skill) not found)",
                               action: #selector(toggleVoice), keyEquivalent: "")
        voice.target = self
        voice.isEnabled = voiceFound || VoiceGuide.isEnabled
        voice.state = VoiceGuide.isEnabled ? .on : .off
        voice.toolTip = "Make Professional and Write as Email follow your \(skill) skill. Proofread stays a spelling and grammar fix."
        menu.addItem(voice)
        item("For Make Professional and Write as Email", nil)
        menu.addItem(.separator())
        item("Also in right-click ▸ Services in most apps", nil)
        return menu
    }

    @objc private func refineSelectionFromMenu() {
        // The menu bar menu leaves the front app and its selection as they were.
        textActions.refineFromShortcut(waitForKeysUp: false)
    }

    @objc private func changeRefineKey() {
        let previous = RefineShortcut.keyCombo()
        // Recording must see the keys, not H2T's own hot keys firing.
        refineHotKey.unregister()
        pasteLastHotKey.unregister()
        shortcutRecorder.record(.keyboard, current: previous?.display ?? "Off") { [weak self] result in
            guard let self else { return }
            switch result {
            case .key(let combo):  RefineShortcut.setKeyCombo(combo)
            case .turnOff:         RefineShortcut.setKeyCombo(nil)
            case .mouse, .cancelled: break
            }
            self.registerPasteLast()
            self.applyRefineShortcuts()
            if case .key(let combo) = result, self.refineKeyTaken {
                RefineShortcut.setKeyCombo(previous)
                self.applyRefineShortcuts()
                self.hud.apply(.notice("\(combo.display) belongs to another app — kept \(previous?.display ?? "Off")"))
                self.hud.collapse(after: 4)
            }
        }
    }

    @objc private func changeRefineMouse() {
        // The current button would otherwise be swallowed before the recorder sees it.
        hotkey.refineMouseButton = nil
        let current = RefineShortcut.mouseButton().map(RefineShortcut.mouseButtonName) ?? "Off"
        shortcutRecorder.record(.mouse, current: current) { [weak self] result in
            switch result {
            case .mouse(let button): RefineShortcut.setMouseButton(button)
            case .turnOff:           RefineShortcut.setMouseButton(nil)
            case .key, .cancelled:   break
            }
            self?.applyRefineShortcuts()
        }
    }

    @objc private func toggleVoice() {
        Defaults.flip(VoiceGuide.enabledKey)
        Log.write("voice skill \(VoiceGuide.skillName) \(VoiceGuide.isEnabled ? "on" : "off")")
    }

    @objc private func turnOffRefineKey() {
        RefineShortcut.setKeyCombo(nil)
        applyRefineShortcuts()
    }

    @objc private func turnOffRefineMouse() {
        RefineShortcut.setMouseButton(nil)
        applyRefineShortcuts()
    }
    @objc private func toggleLoginItem()     { LoginItem.setEnabled(!LoginItem.isEnabled) }

    @objc private func toggleTriggerEnabled(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let option = Trigger(rawValue: raw) else { return }
        let enable = !Defaults.enabledTriggers.contains(option)
        guard enable || Defaults.enabledTriggers.count > 1 else {
            hud.apply(.notice("Keep at least one trigger key on"))
            hud.collapse(after: 2.5)
            return
        }
        Defaults.setTrigger(option, enabled: enable)
        hotkey.triggers = Set(Defaults.enabledTriggers)
        Log.write("trigger \(option.rawValue) \(enable ? "on" : "off") — keys=\(Defaults.enabledTriggers.map(\.rawValue))")

        if enable, option == .fnGlobe {
            // A bare 🌐 press normally shows emoji or switches input source; that
            // would fire twice on a double-tap. Point it at nothing.
            UserDefaults.standard.set(0, forKey: "AppleFnUsageType")
            let task = Process()
            task.launchPath = "/usr/bin/defaults"
            task.arguments = ["write", "com.apple.HIToolbox", "AppleFnUsageType", "-int", "0"]
            try? task.run()
        }
        prepareCleanupWorkers()
        refreshTooltip()
        hud.apply(.notice(enable ? "\(option.title) on — \(Defaults.cleanupModel(for: option).shortTitle) cleanup"
                                 : "\(option.title) off"))
        hud.collapse(after: 2.5)
    }

    @objc private func setTriggerModel(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        let parts = raw.split(separator: "|").map(String.init)
        guard parts.count == 2, let option = Trigger(rawValue: parts[0]),
              let model = CleanupModel(rawValue: parts[1]) else { return }
        Defaults.setCleanupModel(model, for: option)
        Log.write("trigger \(option.rawValue) cleanup model set to \(model.rawValue)")
        prepareCleanupWorkers()
        hud.apply(.notice("\(option.title) → \(model.title)"))
        hud.collapse(after: 2.5)
    }

    @objc private func swapTriggerModels() {
        let keys = Defaults.enabledTriggers
        guard keys.count == 2 else { return }
        let first = Defaults.cleanupModel(for: keys[0])
        let second = Defaults.cleanupModel(for: keys[1])
        Defaults.setCleanupModel(second, for: keys[0])
        Defaults.setCleanupModel(first, for: keys[1])
        Log.write("trigger models swapped — \(keys[0].rawValue):\(second.rawValue) \(keys[1].rawValue):\(first.rawValue)")
        prepareCleanupWorkers()
        hud.apply(.notice("\(keys[0].title) → \(second.shortTitle), \(keys[1].title) → \(first.shortTitle)"))
        hud.collapse(after: 2.5)
    }

    @objc private func setTriggerBehavior(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              TriggerBehavior(rawValue: raw) != nil else { return }
        UserDefaults.standard.set(raw, forKey: Defaults.triggerBehavior)
        applyTriggerBehavior()
        refreshTooltip()
        hud.apply(.notice(Defaults.triggerGesture))
        hud.collapse(after: 2.5)
    }

    @objc private func resetPanelPosition() {
        hud.resetPosition()
    }

    @objc private func toggleCornerButton() {
        Defaults.flip(Defaults.cornerButton)
        let showing = Defaults.bool(Defaults.cornerButton)
        hud.showsIdlePill = showing
        Log.write("idle pill \(showing ? "shown" : "hidden")")

        if !showing {
            // With the pill gone there may be no visible affordance left — this
            // Mac's menu bar is often too full to show another item — so say how
            // to get it back before it disappears.
            hud.apply(.notice("Idle pill hidden. \(Defaults.triggerGesture) still works; the menu-bar icon brings it back."))
            hud.collapse(after: 6)
        }
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        UserDefaults.standard.set(code, forKey: Defaults.language)
        if Defaults.currentTranscriptionProvider == .claude {
            claudeVoice.restartPreparation(language: code)
        }
    }

    @objc private func copyHistory(_ sender: NSMenuItem) {
        let history = UserDefaults.standard.stringArray(forKey: Defaults.history) ?? []
        guard sender.tag < history.count else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(history[sender.tag], forType: .string)
        hud.apply(.notice("Copied to clipboard"))
        hud.collapse(after: 1.2)
    }

    @objc private func openSetup() { setup.show() }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Session

    @objc private func toggle() { toggleSession(trigger: nil) }

    private func toggleSession(trigger: Trigger?) {
        if isRecording {
            stopSession(reason: .hotkey)
        } else if isStartingCapture {
            hud.apply(.notice("Starting the transcription engine…"))
            hud.collapse(after: 2)
        } else if isFinalising {
            hud.apply(.notice("Finishing the previous dictation…"))
            hud.collapse(after: 2)
        } else {
            startSession(trigger: trigger)
        }
    }

    private func startHoldToTalk(_ trigger: Trigger) {
        guard Defaults.currentTriggerBehavior == .holdToTalk else { return }
        startSession(trigger: trigger)
    }

    /// Only releasing the key that started this dictation finishes it.
    private func finishHoldToTalk(_ trigger: Trigger) {
        guard Defaults.currentTriggerBehavior == .holdToTalk, trigger == sessionTrigger else { return }
        if isRecording {
            if let startedAt, Date().timeIntervalSince(startedAt) < Self.accidentalPress {
                // Nothing can be said this quickly. Sending it for transcription
                // only made the next press wait on an answer that never comes.
                cancelSession(reason: "short press")
                hud.apply(.notice("Hold the key while you speak"))
                hud.collapse(after: 2)
                return
            }
            stopSession(reason: .hotkey)
        } else if isStartingCapture {
            sessionGeneration += 1
            claudeVoice.cancelPendingStart()
            isStartingCapture = false
            hotkey.watchForCancel(false)
            activeTranscriptionProvider = nil
            capturedSelection = nil
            hud.apply(.notice("Claude Voice is warming up — hold again in a moment"))
            hud.collapse(after: 2.5)
        }
    }

    /// If another key joins the held modifier, it was a keyboard shortcut rather
    /// than dictation. Throw away any capture that already crossed the hold delay.
    private func cancelHoldToTalk(_ trigger: Trigger) {
        guard Defaults.currentTriggerBehavior == .holdToTalk, trigger == sessionTrigger,
              isRecording || isStartingCapture else { return }
        cancelSession(reason: "shortcut chord")
    }

    private func handleClickAnywhere(at point: CGPoint) {
        let onPill = hud.contains(globalPoint: point)
        Log.write("click seen at \(Int(point.x)),\(Int(point.y)) — recording=\(isRecording) onPill=\(onPill)")
        guard isRecording, Defaults.bool(Defaults.clickToInsert) else { return }
        // A click on the pill is the pill's own business.
        guard !onPill else { return }
        stopSession(reason: .click)
    }

    /// `trigger` is the key that started dictation; nil for the pill, the menu
    /// and the self-test, which use the first enabled key's settings.
    private func startSession(trigger: Trigger? = nil) {
        guard !isRecording, !isStartingCapture, !isFinalising else { return }
        // Dictating is the newer intent; a right-click action still running yields.
        textActions.cancel()
        vocabularyMaintenance.cancel()
        readySoundPlayer.stop()
        editWatcher.cancel()
        sessionRawTranscript = ""
        refinementResult = "raw"
        livePreviewUpdates = 0
        firstLivePreviewLatency = nil
        sessionGeneration += 1
        let generation = sessionGeneration
        isStartingCapture = true
        captureRequestedAt = Date()
        captureStartLatency = 0
        sessionRefinementMode = Defaults.currentRefinementMode
        sessionRefinementProvider = Defaults.currentRefinementProvider
        sessionTrigger = trigger ?? Defaults.primaryTrigger
        sessionCleanupModel = Defaults.cleanupModel(for: sessionTrigger)
        // A previous dictation still waiting for its cleaned text may own the
        // cleanup lanes; this one then cleans up without early drafts.
        sessionUsesParallelCleanup = Defaults.bool(Defaults.parallelCleanupEnabled)
            && sessionRefinementMode.usesCLI && sessionRefinementProvider != .grok
            && tidyJob == nil
        if sessionUsesParallelCleanup {
            parallelCleanup.begin(mode: sessionRefinementMode, provider: sessionRefinementProvider,
                                  model: sessionCleanupModel)
        } else { cancelParallelCleanup() }
        hotkey.watchForCancel(true)
        Log.write("capture requested session=\(generation) trigger=\(sessionTrigger.rawValue)"
            + (trigger == nil ? " (no key)" : "") + " model=\(sessionCleanupModel.rawValue)")
        sessionFrontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        sessionUsesPasteFirst = Defaults.bool(Defaults.pasteFirst) && sessionRefinementMode.usesCLI
            && selfTestPath == nil
        // Electron apps describe their text boxes only when asked; ask now so
        // the answer is ready by the time the words are pasted.
        if sessionUsesPasteFirst, let pid = sessionFrontmostPID { Inserter.enableElectronAccessibility(pid: pid) }

        // Grab the highlighted text now — clicking a destination later would
        // destroy it, and this is the only moment it is reliably present.
        // While the previous dictation is still being tidied, its words may be
        // selected for an instant and its text is about to change length, so a
        // highlight captured now could point at the wrong characters later.
        capturedSelection = tidyJob == nil ? Inserter.captureSelection() : nil

        if selfTestPath != nil {
            beginCapture()
            return
        }

        Recorder.micAuthorization { [weak self] granted in
            guard let self, self.sessionGeneration == generation, self.isStartingCapture else { return }
            guard granted else {
                self.isStartingCapture = false
                self.hotkey.watchForCancel(false)
                self.hud.apply(.notice("Microphone access denied — enable H2T in Privacy & Security ▸ Microphone"))
                self.hud.collapse(after: 4)
                Inserter.openPrivacyPane("Privacy_Microphone")
                return
            }
            self.beginCapture()
        }
    }

    private func beginCapture() {
        let provider = Defaults.currentTranscriptionProvider
        guard provider.supportsTranscription else {
            isStartingCapture = false
            hotkey.watchForCancel(false)
            let message: String
            switch provider {
            case .codex:
                message = "Codex CLI does not currently provide a supported voice command"
            case .grok:
                message = "Grok is kept as a configurable CLI, but is not required for transcription"
            case .claude:
                message = "Claude Code voice transcription is unavailable"
            }
            hud.apply(.notice(message))
            hud.collapse(after: 4)
            return
        }

        guard CLIPathResolver.executableURL(for: provider) != nil else {
            isStartingCapture = false
            hotkey.watchForCancel(false)
            hud.apply(.notice("\(provider.title) is not installed"))
            hud.collapse(after: 4)
            return
        }

        activeTranscriptionProvider = provider
        isStartingCapture = true
        stopReason = .hotkey
        didRunVoiceCommand = false
        lastStopCandidate = nil
        lastPauseCandidate = nil
        hud.apply(.processing("Starting Claude Voice"))
        let generation = sessionGeneration

        claudeVoice.onReady = { [weak self] in
            guard let self, self.isStartingCapture,
                  self.sessionGeneration == generation,
                  self.activeTranscriptionProvider == .claude else { return }
            self.isStartingCapture = false
            self.enterRecordingState()
        }
        claudeVoice.onTranscriptFinalized = { [weak self] transcript, inlineMode in
            guard let self, self.sessionGeneration == generation, self.isFinalising else { return }
            let now = Date()
            self.transcriptionCompletedAt = now
            self.hud.update(text: VoiceCommands.stripAll(transcript)
                .trimmingCharacters(in: .whitespacesAndNewlines))
            if let mode = inlineMode {
                self.refinementStartedAt = now
                self.completedRefinementMode = mode
                self.completedRefinementProvider = .claude
                self.hud.apply(.processing("\(mode.progressTitle) with Claude Code"))
            }
        }
        claudeVoice.onLiveTranscript = { [weak self] partial in
            guard let self, self.sessionGeneration == generation, self.isRecording else { return }
            self.sawLiveWords = true
            self.livePreviewUpdates += 1
            if self.firstLivePreviewLatency == nil {
                let elapsed = Date().timeIntervalSince(self.startedAt ?? Date())
                self.firstLivePreviewLatency = elapsed
                Log.write(String(format: "live_preview first_update=%.3fs session=%d", elapsed, generation))
                Log.write("live_preview first_text=\(partial.count) chars")
            }
            // Early work is speculative; exact final-hook matching controls reuse.
            self.hud.update(text: partial)
            if self.sessionUsesParallelCleanup { self.parallelCleanup.update(partial) }
        }
        claudeVoice.onRecordingConfirmed = { [weak self] in
            guard let self, self.sessionGeneration == generation, self.isRecording, self.selfTestPath == nil else { return }
            let sound = ReadySound(rawValue: UserDefaults.standard.string(forKey: Defaults.readySound) ?? "") ?? .tink
            self.readySoundPlayer.play(sound)
            Log.write("ready_cue confirmed sound=\(sound.rawValue) session=\(generation)")
        }
        claudeVoice.onComplete = { [weak self] result in
            guard let self, self.sessionGeneration == generation, self.isFinalising else { return }
            self.finishSession(with: result)
        }
        claudeVoice.onFailure = { [weak self] message in
            guard let self, self.sessionGeneration == generation else { return }
            // "No words" from a microphone that picked up nothing is a device
            // problem, and saying so saves a second and third failed try.
            let noWords = message.hasPrefix("No speech") || message.contains("no transcript")
            let silent = VoiceWatchdog.microphoneWasSilent(
                buffers: self.levelMeter.lastBuffers, peak: self.levelMeter.lastPeak)
            self.abortSession(message: noWords && silent
                ? VoiceWatchdog.silentMicrophoneMessage(device: AVCaptureDevice.default(for: .audio)?.localizedName)
                : message)
        }
        claudeVoice.start(
            language: UserDefaults.standard.string(forKey: Defaults.language) ?? "en",
            // The voice session's own inline cleanup always runs on Haiku, so a
            // Sonnet key sends raw text and cleans it on its own worker. Pasting
            // first needs the raw text too, whichever key it is — which also
            // means switching early drafts off leaves the cleanup path as it was.
            refinementMode: sessionUsesParallelCleanup || sessionUsesPasteFirst || sessionCleanupModel != .haiku
                ? .raw : sessionRefinementMode,
            refinementProvider: sessionRefinementProvider)
    }

    private func enterRecordingState() {
        isRecording = true
        startedAt = Date()
        captureStartLatency = Date().timeIntervalSince(captureRequestedAt ?? Date())
        refreshIcon()
        hud.listeningHint = hotkey.behavior == .holdToTalk
            ? "Listening… release \(sessionTrigger.title) to finish"
            : "Listening… \(sessionTrigger.gesture(behavior: hotkey.behavior).lowercased()) to finish"
        hud.apply(.listening)
        hapticTap()
        previewLevelTimer?.invalidate()
        previewLevelTimer = nil
        speechHeardAt = nil
        loudBuffers = 0
        sawLiveWords = false
        // Claude Voice needs the meter in every pop-up style: it is how a deaf
        // session or a silent microphone is told apart from a quiet speaker.
        if selfTestPath == nil, PopupStyle.current == .planet || activeTranscriptionProvider == .claude {
            levelMeter.start()
        }
        if let selection = capturedSelection {
            hud.flashTarget("replacing \(selection.range.length) selected characters", for: 3)
        }
        let front = Inserter.frontmostApp()
        hud.update(target: front.name, icon: front.icon)
        hotkey.watchClicks = Defaults.bool(Defaults.clickToInsert)
        hotkey.watchForCancel(true)
        Log.write(String(format: "recording started session=%d startup=%.3fs — watchClicks=%@ input=%@",
                         sessionGeneration, captureStartLatency, String(hotkey.watchClicks),
                         AVCaptureDevice.default(for: .audio)?.localizedName ?? "none"))

        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, let startedAt = self.startedAt else { return }
            self.hud.update(elapsed: Date().timeIntervalSince(startedAt))
            let front = Inserter.frontmostApp()
            self.hud.update(target: front.name, icon: front.icon)
            if self.isRecording, self.activeTranscriptionProvider == .claude,
               VoiceWatchdog.shouldTrip(
                speechHeardFor: self.speechHeardAt.map { Date().timeIntervalSince($0) },
                sawWords: self.sawLiveWords,
                sessionHasShownWords: self.claudeVoice.previewSeenInProcess) {
                Log.write("voice_watchdog tripped — speech heard, no words after \(VoiceWatchdog.patience)s")
                self.levelMeter.stop()
                self.abortSession(message: "Claude Voice wasn't hearing you — restarted. Say it again")
            }
        }
        maxDurationTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: false) { [weak self] _ in
            guard let self, self.isRecording else { return }
            self.stopSession(reason: .hotkey)
        }
    }

    /// Opens Grok Build without interrupting the recording — the mic keeps running
    /// so the rest of the sentence still becomes the prompt.
    private func runOpenGrok() {
        Log.write("voice command: open Grok")
        hud.flashTarget("opening Grok Build…", for: 8)
        GrokLauncher.open { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .opened(let terminal):
                self.hud.flashTarget("Grok Build opened in \(terminal)", for: 2)
            case .failed(let message):
                Log.write("  open Grok failed — \(message)")
                self.hud.flashTarget("couldn't open Grok Build", for: 4)
            }
        }
    }

    /// Stop when "that's it" is the last thing said — but only after a beat of
    /// silence, so a mid-sentence "that's it exactly" cannot cut someone off. Any
    /// further speech cancels the pending stop.
    private func considerVoiceStop(after text: String) {
        if ProcessInfo.processInfo.environment["H2T_TRACE_STOP"] != nil {
            Log.write("  stop candidate chars=\(text.count) ends=\(VoiceCommands.endsWithStopPhrase(text)) "
                + "pending=\(pendingVoiceStop != nil)")
        }

        guard Defaults.bool(Defaults.stopPhrase), isRecording,
              VoiceCommands.endsWithStopPhrase(text)
        else {
            // Speech continued past the phrase, or the feature is off — stand down.
            pendingVoiceStop?.cancel()
            pendingVoiceStop = nil
            lastStopCandidate = nil
            return
        }

        // Only a CHANGE in what was said restarts the countdown. The server
        // re-sends an unchanged partial every couple of hundred milliseconds while
        // it works through the audio, and treating those as new speech pushed the
        // deadline back forever, so the stop never fired at all.
        if text == lastStopCandidate, pendingVoiceStop != nil { return }
        lastStopCandidate = text

        pendingVoiceStop?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRecording else { return }
            Log.write("voice stop: heard the finish phrase")
            self.hud.flashTarget("finishing…", for: 2)
            self.stopSession(reason: .voice)
        }
        pendingVoiceStop = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    /// Escape or a hold-to-talk chord during a recording — throw it away.
    private func cancelSession(reason: String = "Escape") {
        guard isRecording || isStartingCapture || isFinalising else { return }
        readySoundPlayer.stop()
        sessionGeneration += 1
        Log.write("cancelled by \(reason)")
        let wasStarting = isStartingCapture
        isRecording = false
        isStartingCapture = false
        isFinalising = false
        refinementTask?.cancel()
        refinementTask = nil
        cancelParallelCleanup()
        abandonPasteFirst()
        capturedSelection = nil
        pendingVoiceStop?.cancel()
        pendingVoiceStop = nil
        pendingPauseStop?.cancel()
        pendingPauseStop = nil
        hotkey.watchClicks = false
        hotkey.watchForCancel(false)
        invalidateTimers()
        if activeTranscriptionProvider == .claude {
            if wasStarting { claudeVoice.cancelPendingStart() }
            else { claudeVoice.cancel() }
        }
        activeTranscriptionProvider = nil
        recorder.stop()
        levelMeter.stop()
        refreshIcon()
        hud.apply(.notice("Cancelled"))
        hud.collapse(after: 0.9)
    }

    /// Finish once the words stop arriving.
    ///
    /// Silence is judged by the transcript going quiet rather than by microphone
    /// level, because a noisy room keeps the level up while nobody is speaking.
    /// The timer only restarts when the words actually change, so a server
    /// re-sending an unchanged partial cannot hold the session open forever.
    private func armPauseStop(after text: String) {
        let window = Defaults.pause
        guard window > 0, isRecording, !text.isEmpty, text != lastPauseCandidate else { return }
        lastPauseCandidate = text

        pendingPauseStop?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRecording else { return }
            Log.write("pause stop: \(String(format: "%.1f", window))s without new speech")
            self.hud.flashTarget("finishing…", for: 2)
            self.stopSession(reason: .voice)
        }
        pendingPauseStop = work
        DispatchQueue.main.asyncAfter(deadline: .now() + window, execute: work)
    }

    private func stopSession(reason: StopReason) {
        guard isRecording else { return }
        hapticTap()
        levelMeter.stop()
        readySoundPlayer.stop()
        isRecording = false
        isFinalising = true
        stopReason = reason
        finaliseStartedAt = Date()
        transcriptionCompletedAt = nil
        refinementStartedAt = nil
        refinementCompletedAt = nil
        completedRefinementMode = .raw
        completedRefinementProvider = nil
        // Stop the recording first: its results arrive asynchronously, and the
        // icon, log and HUD work below would otherwise delay the key press.
        if activeTranscriptionProvider == .claude {
            claudeVoice.finish()
        }
        pendingVoiceStop?.cancel()
        pendingVoiceStop = nil
        pendingPauseStop?.cancel()
        pendingPauseStop = nil
        hotkey.watchClicks = false
        hotkey.watchForCancel(true)
        invalidateTimers()
        refreshIcon()

        Log.write("stop (\(reason == .click ? "click" : (reason == .voice ? "voice" : "hotkey/pill"))) — finalising with \(activeTranscriptionProvider?.title ?? "unknown transcription engine")")
        hud.apply(.processing("Transcribing"))
    }

    private func finishSession(with result: ClaudeVoiceCompletion) {
        isStartingCapture = false
        activeTranscriptionProvider = nil
        let text = result.transcript
        if transcriptionCompletedAt == nil { transcriptionCompletedAt = Date() }
        if !didRunVoiceCommand, VoiceCommands.containsOpenGrok(text) {
            didRunVoiceCommand = true
            runOpenGrok()
        }
        // The command phrase must never reach the target app.
        let trimmed = VoiceCommands.stripAll(text).trimmingCharacters(in: .whitespacesAndNewlines)
        sessionRawTranscript = trimmed
        guard !trimmed.isEmpty else {
            cancelParallelCleanup()
            isFinalising = false
            hotkey.watchForCancel(false)
            refreshIcon()
            if didRunVoiceCommand {
                hud.apply(.notice("Opened Grok Build"))
                hud.collapse(after: 1.6)
            } else {
                hud.apply(.notice("No speech detected"))
                hud.collapse(after: 4)
            }
            return
        }

        hud.update(text: trimmed)

        // The previous dictation is still waiting for its cleaned text. Both go
        // to the same field and the same cleanup worker, so this one follows it.
        if let job = tidyJob, job.inBackground {
            waitForTidy(job) { [weak self] in self?.deliverTranscript(trimmed, result: result) }
            return
        }
        deliverTranscript(trimmed, result: result)
    }

    /// From a final transcript to text in the field: cleanup, then delivery.
    private func deliverTranscript(_ trimmed: String, result: ClaudeVoiceCompletion) {
        if let inlineMode = result.refinementMode {
            refinementResult = "fallback"
            refinementCompletedAt = Date()
            completedRefinementMode = inlineMode
            completedRefinementProvider = .claude
            if let message = result.refinementMessage {
                Log.write("  refinement fallback — \(message)")
                hud.flashTarget(message, for: 4)
                completeSession(with: trimmed)
                return
            }
            guard let refinedText = result.refinedText else {
                let message = "Claude returned no cleanup — using raw text"
                Log.write("  refinement fallback — \(message)")
                hud.flashTarget(message, for: 4)
                completeSession(with: trimmed)
                return
            }
            let refined = VoiceCommands.stripAll(refinedText)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let outcome = CLIRefiner.validatedOutcome(
                original: trimmed,
                candidate: refined,
                mode: inlineMode,
                provider: .claude)
            refinementResult = outcome.didRefine ? "refined" : "fallback"
            if let message = outcome.message {
                Log.write("  refinement fallback — \(message)")
                hud.flashTarget(message, for: 4)
            }
            completeSession(with: outcome.text)
            return
        }

        let mode = sessionRefinementMode
        completedRefinementMode = mode
        guard mode.usesCLI else {
            completeSession(with: trimmed)
            return
        }

        let provider = sessionRefinementProvider
        completedRefinementProvider = provider
        refinementStartedAt = Date()
        hud.apply(.processing("\(mode.progressTitle) with \(provider.title)"))
        hud.update(text: trimmed)
        let generation = sessionGeneration
        let job = makeTidyJob(raw: trimmed)
        let receive: (RefinementOutcome) -> Void = { [weak self] outcome in
            guard let self else { return }
            guard let job else {
                guard self.sessionGeneration == generation, self.isFinalising else { return }
                self.refinementTask = nil
                self.refinementCompletedAt = Date()
                self.refinementResult = outcome.didRefine ? "refined" : "fallback"
                if let message = outcome.message {
                    Log.write("  refinement fallback — \(message)")
                    self.hud.flashTarget(message, for: 4)
                }
                self.completeSession(with: outcome.text)
                return
            }
            // Pasting first: the answer belongs to the job, which may by now be
            // finishing in the background while the next dictation records.
            guard job.isLive else { return }
            job.cleanup = nil
            job.timing.refinementCompleted = Date()
            job.timing.result = outcome.didRefine ? "refined" : "fallback"
            if !job.inBackground {
                // Still this dictation's turn; an ordinary single paste may follow.
                self.refinementTask = nil
                self.refinementCompletedAt = job.timing.refinementCompleted
                self.refinementResult = job.timing.result
            }
            if let message = outcome.message {
                Log.write("  refinement fallback — \(message)")
                if !self.isBusyWithNewerDictation(than: job) { self.hud.flashTarget(message, for: 4) }
            }
            job.sequencer.cleanupFinished(text: outcome.text, didRefine: outcome.didRefine)
        }
        // Before cleanup starts: a reused early draft can answer at once, and
        // then the cleaned text simply goes in on its own.
        if let job {
            tidyJob = job
            tidyGate.enter()
            job.holdsParallelCleanup = sessionUsesParallelCleanup
            job.sequencer.begin(raw: trimmed) { [weak self] ending in self?.finishTidy(job, ending) }
        }
        if sessionUsesParallelCleanup {
            parallelCleanup.finish(trimmed, completion: receive)
        } else {
            refinementTask = CLIRefiner.refine(trimmed, mode: mode, provider: provider,
                                               model: sessionCleanupModel, completion: receive)
        }
    }

    /// Everything after the text is final, whichever way it got there. The
    /// self-test lives on this path too — routing it around the real one is how
    /// three separate features ended up appearing to pass while untested.
    private func completeSession(with trimmed: String) {
        // Stay busy until insertion has been posted. A new recording must not
        // replace the selection or timers belonging to this pending delivery.
        remember(trimmed)
        if selfTestPath != nil {
            FileHandle.standardError.write(Data("SELFTEST RESULT: \(trimmed)\n".utf8))
            // Lets a test wait for background work (e.g. launching Grok) to finish.
            let hold = Double(ProcessInfo.processInfo.environment["H2T_SELFTEST_HOLD"] ?? "") ?? 0
            guard ProcessInfo.processInfo.environment["H2T_SELFTEST_INSERT"] != nil else {
                hud.apply(.delivered(nil))
                hud.collapse(after: 0.7)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2 + hold) { NSApp.terminate(nil) }
                return
            }
            FileHandle.standardError.write(Data("SELFTEST FOCUS: \(Inserter.describeFocus())\n".utf8))
            let testSelection = self.capturedSelection
            self.capturedSelection = nil
            Inserter.insert(trimmed,
                            atEndOfField: Defaults.bool(Defaults.insertAtEnd),
                            replacing: testSelection) { outcome in
                let method: String
                switch outcome.method {
                case .accessibility: method = "accessibility"
                case .clipboard:     method = "clipboard-fallback"
                case .blocked:       method = "BLOCKED (no Accessibility)"
                case .interrupted:   method = "INTERRUPTED (clipboard changed)"
                }
                self.hud.apply(.delivered(outcome.app))
                self.hud.update(text: trimmed)
                // Success is reported as soon as ⌘V is posted, so give the target
                // app a moment to actually apply it before reading back.
                Thread.sleep(forTimeInterval: 0.6)
                self.hud.collapse(after: 0.7)
                let readback = Inserter.focusedFieldValue() ?? "<field not readable>"
                FileHandle.standardError.write(Data("""
                SELFTEST METHOD: \(method) → \(outcome.app ?? "unknown app")
                SELFTEST FIELD NOW: \(readback)

                """.utf8))
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { NSApp.terminate(nil) }
            }
            return
        }

        deliver(trimmed)
    }

    /// Put the finished text into the focused app.
    private func deliver(_ trimmed: String) {
        let elapsed = Date().timeIntervalSince(finaliseStartedAt ?? Date())
        let settle = DeliveryTiming.remainingSettle(after: elapsed, clicked: stopReason == .click)
        let generation = sessionGeneration

        DispatchQueue.main.asyncAfter(deadline: .now() + settle) { [weak self] in
            guard let self, self.sessionGeneration == generation, self.isFinalising else { return }
            let selection = self.capturedSelection
            self.capturedSelection = nil
            let learningTarget = PostInsertEditWatcher.target()
            let front = NSWorkspace.shared.frontmostApplication
            let frontPID = front?.processIdentifier
            // Clicking picks the destination on purpose; any other change of app
            // while talking is a popup or switch the words may have missed.
            let likelyMissed = self.stopReason != .click && frontPID != self.sessionFrontmostPID
            Inserter.insert(trimmed,
                            atEndOfField: Defaults.bool(Defaults.insertAtEnd),
                            replacing: selection,
                            shouldInsert: { [weak self] in
                                self?.sessionGeneration == generation && self?.isFinalising == true
                            }) { outcome in
                guard self.sessionGeneration == generation else { return }
                self.isFinalising = false
                self.hotkey.watchForCancel(false)
                self.refreshIcon()
                switch outcome.method {
                case .accessibility, .clipboard:
                    self.recordDelivery(inField: trimmed, final: trimmed, learningTarget: learningTarget)
                    if self.sessionUsesPasteFirst, !likelyMissed, let bundleID = front?.bundleIdentifier,
                       !RemoteScreen.isRemote(bundleID), self.pasteFirstRecord(bundleID) == nil {
                        self.probePasteFirst(payload: outcome.payload, bundleID: bundleID, generation: generation)
                    }
                    if likelyMissed {
                        Self.copyToClipboard(trimmed)
                        Log.write("  → app changed during dictation; transcript left on clipboard")
                        self.hud.apply(.notice("Another app came to the front — copied, press ⌘V to paste"))
                        self.hud.collapse(after: 4)
                    } else if self.refinementResult == "fallback" {
                        // Cleanup failed and raw text went in: say so briefly.
                        self.hud.apply(.deliveredRaw(outcome.app))
                        self.hud.update(text: trimmed)
                        self.hud.collapse(after: 2.5)
                    } else {
                        // The text on screen is the confirmation; close at once.
                        self.hud.collapse(after: 0)
                    }
                    self.scheduleDictionaryReview()
                case .blocked:
                    self.hud.apply(.notice("Grant Accessibility to H2T so it can write into apps"))
                    self.hud.collapse(after: 4)
                    Inserter.requestTrust()
                case .interrupted:
                    self.hud.apply(.notice("Clipboard changed — press ⌃⌥V to paste the transcript"))
                    self.hud.collapse(after: 4)
                }
            }
        }
    }

    /// What every successful delivery records once the final text is known.
    /// A dictation finishing in the background passes its own copies, because
    /// the session's values may already belong to the next one.
    private func recordDelivery(inField: String, final: String, learningTarget: AXUIElement?,
                                raw: String? = nil, timing: LatencySnapshot? = nil,
                                latencyNote: String = "") {
        logLatency(timing, insertedAt: Date(), note: latencyNote)
        editWatcher.start(inserted: inField, target: learningTarget)
        let raw = raw ?? sessionRawTranscript
        DispatchQueue.global(qos: .utility).async {
            do { try VocabularyStore.shared.observe(original: raw, final: final) }
            catch { Log.write("dictionary: could not save dictation suggestions") }
        }
    }

    // MARK: Paste now, tidy after

    private func pasteFirstRecord(_ bundleID: String) -> Int? {
        (UserDefaults.standard.dictionary(forKey: Defaults.pasteFirstApps) as? [String: Int])?[bundleID]
    }

    private func setPasteFirstRecord(_ bundleID: String, _ record: Int?) {
        var all = (UserDefaults.standard.dictionary(forKey: Defaults.pasteFirstApps) as? [String: Int]) ?? [:]
        all[bundleID] = record
        UserDefaults.standard.set(all, forKey: Defaults.pasteFirstApps)
    }

    /// A job only where a swap has been shown to be safe: the switch is on,
    /// the words are going to the app the dictation started in, and that app
    /// has passed the read-only check.
    private func makeTidyJob(raw: String) -> TidyJob? {
        guard sessionUsesPasteFirst, Inserter.isTrusted,
              let front = NSWorkspace.shared.frontmostApplication, let bundleID = front.bundleIdentifier,
              !RemoteScreen.isRemote(bundleID),
              stopReason == .click || front.processIdentifier == sessionFrontmostPID,
              SwapTrust.allowsPasteFirst(pasteFirstRecord(bundleID)) else { return nil }
        let job = TidyJob(raw: raw, bundleID: bundleID, timing: latencySnapshot())
        let tidy = PasteThenTidy(hooks: .init(
            pasteRaw: { [weak self, weak job] raw, stillWanted, done in
                guard let self, let job else { return }
                self.pasteRawFirst(job, raw: raw, stillWanted: stillWanted, done: done)
            },
            locate: { [weak self, weak job] payload, done in
                guard let self, let job else { return }
                self.locatePaste(job, payload: payload, done: done)
            },
            swap: { [weak self, weak job] payload, done in
                guard let self, let job else { return }
                self.swapPaste(job, payload: payload, done: done)
            }))
        tidy.onEvent = { Log.write($0) }
        job.sequencer = tidy
        return job
    }

    /// Any dictation under way now is newer than a job that was handed off.
    private func isBusyWithNewerDictation(than job: TidyJob) -> Bool {
        job.inBackground && (isRecording || isStartingCapture || isFinalising)
    }

    /// Early drafts and the final cleanup share one object. A previous
    /// dictation finishing in the background keeps its cleanup.
    private func cancelParallelCleanup() {
        if let job = tidyJob, job.inBackground, job.holdsParallelCleanup { return }
        parallelCleanup.cancel()
    }

    private func pasteRawFirst(_ job: TidyJob, raw: String, stillWanted: @escaping () -> Bool,
                               done: @escaping (String?) -> Void) {
        let elapsed = Date().timeIntervalSince(finaliseStartedAt ?? Date())
        let settle = DeliveryTiming.remainingSettle(after: elapsed, clicked: stopReason == .click)
        let generation = sessionGeneration
        let live: () -> Bool = { [weak self, weak job] in
            self?.sessionGeneration == generation && self?.isFinalising == true
                && job?.isLive == true && stillWanted()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) { [weak self] in
            guard let self, live() else { return }
            let selection = self.capturedSelection
            self.capturedSelection = nil
            job.learningTarget = PostInsertEditWatcher.target()
            Inserter.insert(raw,
                            atEndOfField: Defaults.bool(Defaults.insertAtEnd),
                            replacing: selection,
                            shouldInsert: live) { outcome in
                guard job.isLive, self.sessionGeneration == generation else { return }
                switch outcome.method {
                case .accessibility, .clipboard:
                    job.method = outcome.method
                    job.app = outcome.app
                    job.rawPastedAt = Date()
                    self.handOff(job)
                    done(outcome.payload)
                case .blocked, .interrupted:
                    done(nil)
                }
            }
        }
    }

    /// The words are in the field. From here the dictation finishes on its own
    /// and no longer keeps the next one waiting: the trigger key works again.
    private func handOff(_ job: TidyJob) {
        job.inBackground = true
        job.cleanup = refinementTask
        refinementTask = nil
        isFinalising = false
        hotkey.watchForCancel(false)
        refreshIcon()
    }

    /// The paste is on its way; give the app a moment to show it.
    private func locatePaste(_ job: TidyJob, payload: String, waited: TimeInterval = 0,
                             done: @escaping (Bool) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, job.isLive else { return }
            if let landing = Inserter.landing(of: payload) {
                job.landing = landing
                done(true)
            } else if waited >= 0.5 {
                done(false)
            } else {
                self.locatePaste(job, payload: payload, waited: waited + 0.05, done: done)
            }
        }
    }

    private func swapPaste(_ job: TidyJob, payload: String, done: @escaping (String?) -> Void) {
        guard let landing = job.landing else { return done("not_found") }
        Inserter.replace(landing, with: payload,
                         viaAccessibility: job.method == .accessibility,
                         shouldInsert: { job.isLive },
                         completion: done)
    }

    /// Escape or an abort before the raw words were pasted. Once they are in
    /// the field the dictation finishes in the background and is left alone.
    private func abandonPasteFirst() {
        if let job = tidyJob, !job.inBackground { giveUp(on: job, reason: "cancelled") }
    }

    /// Stop waiting for a dictation's cleaned text. Words already pasted stay
    /// as spoken, and are what "Paste last dictation" then offers.
    private func giveUp(on job: TidyJob, reason: String) {
        guard job.isLive else { return }
        job.isLive = false
        let pasted = job.sequencer.cancel()
        job.cleanup?.cancel()
        job.cleanup = nil
        if job.inBackground, job.holdsParallelCleanup { parallelCleanup.cancel() }
        if pasted { remember(job.raw) }
        Log.write("paste_then_tidy phase=given_up reason=\(reason)")
        closeTidy(job)
    }

    /// The job is over; a dictation that waited for it goes ahead.
    private func closeTidy(_ job: TidyJob) {
        if tidyJob === job { tidyJob = nil }
        tidyGate.leave()
    }

    /// The previous dictation gets a few seconds to finish. Past that its
    /// cleanup is stuck, and the new dictation must not wait on it.
    private func waitForTidy(_ job: TidyJob, then work: @escaping () -> Void) {
        let generation = sessionGeneration
        Log.write("paste_then_tidy phase=next_waiting")
        tidyGate.afterCurrent { [weak self] in
            guard let self, self.sessionGeneration == generation, self.isFinalising else { return }
            work()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.sessionGeneration == generation, self.isFinalising,
                  self.tidyJob === job, job.isLive else { return }
            self.giveUp(on: job, reason: "superseded")
        }
    }

    private func finishTidy(_ job: TidyJob, _ ending: PasteThenTidy.Ending) {
        guard job.isLive else { return }
        job.isLive = false
        if case .single(let text) = ending {
            // Nothing was pasted early, so this is still the dictation's own
            // turn: the ordinary single paste.
            closeTidy(job)
            completeSession(with: text)
            return
        }

        // The words went in a while ago and a newer dictation may be under way.
        // Its pop-up and state are left alone.
        let newer = isBusyWithNewerDictation(than: job)
        let target = newer ? nil : job.learningTarget
        let firstPaste = job.rawPastedAt.flatMap { pasted in
            job.timing.started.map { pasted.timeIntervalSince($0) }
        } ?? -1
        func note(_ swap: String) -> String { String(format: " first_paste=%.3fs swap=%@", firstPaste, swap) }

        switch ending {
        case .single:
            break
        case .unchanged(let text):
            remember(text)
            recordDelivery(inField: text, final: text, learningTarget: target,
                           raw: job.raw, timing: job.timing, latencyNote: note("none"))
            if !newer {
                if job.timing.result == "fallback" {
                    hud.apply(.deliveredRaw(job.app))
                    hud.update(text: text)
                    hud.collapse(after: 2.5)
                } else {
                    hud.collapse(after: 0)
                }
            }
            closeTidy(job)
        case .swapped(let text):
            remember(text)
            recordDelivery(inField: text, final: text, learningTarget: target,
                           raw: job.raw, timing: job.timing, latencyNote: note("done"))
            if !newer { hud.collapse(after: 0) }
            guard let landing = job.landing else { closeTidy(job); break }
            let swapped = SwapPlan.payload(cleaned: text, rawPayload: landing.selection.text, raw: job.raw)
            // Checked after the fact so the pop-up closes at once. A dictation
            // waiting its turn goes in only after this check, so its words can
            // never be mistaken for a swap that went wrong.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                let landed = Inserter.confirmsSwap(landing, with: swapped)
                let record = SwapTrust.afterSwap(self.pasteFirstRecord(job.bundleID), done: landed)
                self.setPasteFirstRecord(job.bundleID, record)
                Log.write("paste_then_tidy phase=verified landed=\(landed) app=\(job.bundleID) record=\(record)")
                self.closeTidy(job)
            }
        case .kept(let final, let reason):
            // The cleaned text is what history and ⌃⌥V offer. Edits to raw
            // words are not spelling corrections, so nothing is learned from them.
            remember(final)
            recordDelivery(inField: job.raw, final: final, learningTarget: nil,
                           raw: job.raw, timing: job.timing, latencyNote: note("kept:" + reason))
            var record = pasteFirstRecord(job.bundleID) ?? 0
            if SwapTrust.countsAgainstApp(reason: reason) {
                record = SwapTrust.afterSwap(record, done: false)
                setPasteFirstRecord(job.bundleID, record)
                Log.write("paste_then_tidy phase=strike app=\(job.bundleID) record=\(record)")
            }
            if !newer {
                if SwapTrust.countsAgainstApp(reason: reason) {
                    hud.apply(.notice("Left as spoken — ⌃⌥V pastes the tidied text"))
                    hud.collapse(after: 4)
                } else {
                    // Sending or clicking away early is the user's choice:
                    // the pop-up closes without a message.
                    hud.collapse(after: 0)
                }
            }
            closeTidy(job)
        }
        scheduleDictionaryReview()
    }

    /// Read-only check after an ordinary delivery: does this app show pasted
    /// text exactly at the caret? Nothing is selected or changed. Only apps
    /// that pass will paste first.
    private func probePasteFirst(payload: String, bundleID: String, generation: Int, waited: TimeInterval = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.sessionGeneration == generation, !payload.isEmpty,
                  NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID else { return }
            let passed = Inserter.landing(of: payload) != nil
            if passed || waited >= 0.45 {
                self.setPasteFirstRecord(bundleID, SwapTrust.afterProbe(self.pasteFirstRecord(bundleID), passed: passed))
                Log.write("paste_then_tidy phase=\(passed ? "app_proven" : "app_unproven") app=\(bundleID)")
            } else {
                self.probePasteFirst(payload: payload, bundleID: bundleID, generation: generation, waited: waited + 0.15)
            }
        }
    }

    /// H2T_SWAPTEST=swap|edited pastes a test sentence into TextEdit's focused
    /// document and swaps it, with no microphone or CLI, and reports to stderr.
    /// It refuses to touch any other app.
    private func runSwapSelfTest(_ mode: String) {
        func finish(_ line: String) {
            FileHandle.standardError.write(Data("SWAPTEST \(line)\n".utf8))
            if ProcessInfo.processInfo.environment["H2T_SWAPTEST_CLOSE"] != nil,
               NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit",
               let down = CGEvent(keyboardEventSource: nil, virtualKey: 13, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: 13, keyDown: false) {
                down.flags = .maskCommand      // ⌘W: close the test document
                up.flags = .maskCommand
                down.post(tap: .cgAnnotatedSessionEventTap)
                up.post(tap: .cgAnnotatedSessionEventTap)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSApp.terminate(nil) }
        }
        let raw = "um so this is the the raw test sentence"
        let cleaned = "So this is the test sentence."
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.TextEdit" else {
                return finish("ABORT frontmost app is not TextEdit")
            }
            Inserter.insert(raw, atEndOfField: true) { outcome in
                let payload = outcome.payload
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    guard let landing = Inserter.landing(of: payload) else {
                        return finish("FAIL not located method=\(outcome.method)")
                    }
                    let swap = SwapPlan.payload(cleaned: cleaned, rawPayload: payload, raw: raw)
                    let replace = {
                        Inserter.replace(landing, with: swap, viaAccessibility: outcome.method == .accessibility,
                                         shouldInsert: { true }) { reason in
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                let field = Inserter.focusedFieldValue() ?? ""
                                finish("method=\(outcome.method) leading_space=\(payload.hasPrefix(" ")) "
                                    + "reason=\(reason ?? "none") swapped=\(Inserter.confirmsSwap(landing, with: swap)) "
                                    + "raw_still_there=\(field.contains(raw)) cleaned_there=\(field.contains(cleaned))")
                            }
                        }
                    }
                    if mode == "edited" {
                        // Stand in for the user typing before the cleaned text arrives.
                        Inserter.insert("!", atEndOfField: false) { _ in
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: replace)
                        }
                    } else {
                        replace()
                    }
                }
            }
        }
    }

    /// Everything a timing line needs, as it stands for the current dictation.
    private func latencySnapshot() -> LatencySnapshot {
        LatencySnapshot(started: finaliseStartedAt,
                        transcriptDone: transcriptionCompletedAt,
                        refinementStarted: refinementStartedAt,
                        refinementCompleted: refinementCompletedAt,
                        mode: completedRefinementMode,
                        provider: completedRefinementProvider,
                        startup: captureStartLatency,
                        session: sessionGeneration,
                        trigger: sessionTrigger.rawValue,
                        result: refinementResult,
                        previewUpdates: livePreviewUpdates,
                        firstPreview: firstLivePreviewLatency ?? -1,
                        model: completedRefinementProvider == .claude ? sessionCleanupModel.rawValue : "-")
    }

    private func logLatency(_ timing: LatencySnapshot? = nil, insertedAt: Date, note: String = "") {
        let timing = timing ?? latencySnapshot()
        guard let started = timing.started else { return }
        let transcriptDone = timing.transcriptDone ?? started
        let readyToInsert = timing.refinementCompleted ?? transcriptDone
        let transcription = transcriptDone.timeIntervalSince(started)
        let refinement = timing.refinementCompleted.map { completed in
            completed.timeIntervalSince(timing.refinementStarted ?? transcriptDone)
        } ?? 0
        let insertion = insertedAt.timeIntervalSince(readyToInsert)
        let total = insertedAt.timeIntervalSince(started)
        let engine = timing.provider?.rawValue ?? "off"
        let line = String(
            format: "latency transcription=%.3fs refinement=%.3fs insertion=%.3fs total=%.3fs mode=%@ engine=%@",
            transcription,
            refinement,
            insertion,
            total,
            timing.mode.rawValue,
            engine)
        let diagnostic = line + String(format: " startup=%.3fs session=%d trigger=%@ result=%@ version=%@ preview_updates=%d first_preview=%.3fs model=%@",
                                      timing.startup, timing.session, timing.trigger,
                                      timing.result, Build.version, timing.previewUpdates,
                                      timing.firstPreview, timing.model)
        Log.write("  \(diagnostic + note)")
        latencyLogger.info("\(diagnostic + note, privacy: .public)")
    }

    private func abortSession(message: String) {
        sessionGeneration += 1
        Log.write("aborted — \(message)")
        isRecording = false
        isStartingCapture = false
        isFinalising = false
        refinementTask?.cancel()
        refinementTask = nil
        cancelParallelCleanup()
        abandonPasteFirst()
        pendingVoiceStop?.cancel()
        pendingVoiceStop = nil
        pendingPauseStop?.cancel()
        pendingPauseStop = nil
        hotkey.watchClicks = false
        hotkey.watchForCancel(false)
        invalidateTimers()
        if activeTranscriptionProvider == .claude {
            claudeVoice.cancel()
        }
        activeTranscriptionProvider = nil
        recorder.stop()
        levelMeter.stop()
        refreshIcon()
        hud.apply(.notice(message))
        hud.collapse(after: 4)
    }

    private func invalidateTimers() {
        [silenceTimer, maxDurationTimer, tickTimer, selfTestTimer].forEach { $0?.invalidate() }
        silenceTimer = nil
        maxDurationTimer = nil
        tickTimer = nil
        selfTestTimer = nil
    }

    @objc private func setPanelBackground(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, PanelBackground(rawValue: raw) != nil else { return }
        UserDefaults.standard.set(raw, forKey: PanelBackground.key)
        NotificationCenter.default.post(name: PanelBackground.didChange, object: nil)
        if !isRecording && !isStartingCapture && !isFinalising { previewHUD() }
    }

    /// ⌃⌥V: put the last dictation wherever the caret is now.
    private func pasteLastDictation() {
        guard !isRecording, !isStartingCapture, !isFinalising,
              let last = UserDefaults.standard.stringArray(forKey: Defaults.history)?.first
        else { return }
        Log.write("paste-last requested (\(last.count) chars)")
        Inserter.insert(last, atEndOfField: false) { _ in }
    }

    private static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func remember(_ text: String) {
        var history = UserDefaults.standard.stringArray(forKey: Defaults.history) ?? []
        history.insert(text, at: 0)
        UserDefaults.standard.set(Array(history.prefix(20)), forKey: Defaults.history)
    }

    func applicationWillTerminate(_ notification: Notification) {
        vocabularyMaintenance.cancel()
        readySoundPlayer.stop()
        editWatcher.cancel()
        refinementTask?.cancel()
        textActions.cancel()
        if let job = tidyJob { giveUp(on: job, reason: "quit") }
        levelMeter.stop()
        parallelCleanup.cancel()
        claudeVoice.shutdown()
        CLIRefiner.shutdown()
    }
}

// MARK: - Paste now, tidy after

/// The numbers behind one timing line.
private struct LatencySnapshot {
    var started: Date?
    var transcriptDone: Date?
    var refinementStarted: Date?
    var refinementCompleted: Date?
    var mode: RefinementMode
    var provider: RefinementProvider?
    var startup: TimeInterval
    var session: Int
    var trigger: String
    var result: String
    var previewUpdates: Int
    var firstPreview: TimeInterval
    var model: String
}

/// One dictation whose words are pasted first and tidied after. It carries its
/// own copy of everything it needs: once the words are in the field the next
/// dictation may start, and the session's values then belong to that one.
private final class TidyJob {
    let raw: String
    let bundleID: String
    var timing: LatencySnapshot
    var sequencer: PasteThenTidy!
    var app: String?
    var landing: Inserter.Landing?
    var method = Inserter.Method.clipboard
    var learningTarget: AXUIElement?
    var rawPastedAt: Date?
    /// The cleanup request, once the job has taken it over from the session.
    var cleanup: RefinementTask?
    var holdsParallelCleanup = false
    var isLive = true
    /// The words are in the field; the dictation no longer blocks a new one.
    var inBackground = false

    init(raw: String, bundleID: String, timing: LatencySnapshot) {
        self.raw = raw
        self.bundleID = bundleID
        self.timing = timing
    }
}

// MARK: - Login item

enum LoginItem {
    static let label = "io.github.diliprt.h2t"
    static var plistPath: String { NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist" }
    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plistPath) }

    static func setEnabled(_ enabled: Bool) {
        let fm = FileManager.default
        if enabled {
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": ["/usr/bin/open", "-a", Bundle.main.bundlePath],
                "RunAtLoad": true,
            ]
            try? fm.createDirectory(atPath: NSHomeDirectory() + "/Library/LaunchAgents",
                                    withIntermediateDirectories: true)
            let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try? data?.write(to: URL(fileURLWithPath: plistPath))
        } else {
            try? fm.removeItem(atPath: plistPath)
        }
    }
}

// MARK: - Entry point

if let destination = ClaudeVoiceHook.destination(from: CommandLine.arguments) {
    exit(ClaudeVoiceHook.run(
        destination: destination,
        control: ClaudeVoiceHook.control(from: CommandLine.arguments)))
}
if let destination = ClaudeCleanupHook.destination(from: CommandLine.arguments) {
    exit(ClaudeCleanupHook.run(destination: destination))
}
if let destination = ClaudeContextResetHook.destination(from: CommandLine.arguments) {
    exit(ClaudeContextResetHook.run(destination: destination))
}

let app = NSApplication.shared
let delegate = H2TApp()
app.delegate = delegate
app.run()
