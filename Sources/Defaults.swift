import Foundation

/// Every setting, and what a new user starts with.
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
    /// Paste the words as spoken, then swap in the cleaned text.
    static let pasteFirst = "pasteFirstEnabled"
    /// Per-app record for pasting first (see SwapTrust).
    static let pasteFirstApps = "pasteFirstApps"
    /// A trackpad tap when recording starts and stops.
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
        let hadTrigger = UserDefaults.standard.object(forKey: trigger) != nil
        let legacySingleTapValue = UserDefaults.standard.object(forKey: legacySingleTap) as? Bool
        UserDefaults.standard.register(defaults: [
            language: "en",
            cornerButton: false,
            insertAtEnd: true,
            clickToInsert: true,
            trigger: Trigger.fnGlobe.rawValue,
            triggerCleanupModels: [Trigger.fnGlobe.rawValue: CleanupModel.haiku.rawValue,
                                   Trigger.rightCommand.rawValue: CleanupModel.sonnet.rawValue],
            legacySingleTap: true,
            triggerBehavior: TriggerBehavior.holdToTalk.rawValue,
            stopPhrase: true,
            pauseSeconds: 3.0,
            legacyPolish: false,
            refinementMode: RefinementMode.polish.rawValue,
            lastRefinementMode: RefinementMode.polish.rawValue,
            refinementProvider: RefinementProvider.claude.rawValue,
            parallelCleanupEnabled: false,
            pasteFirst: true,
            haptics: true,
            transcriptionProvider: TranscriptionProvider.claude.rawValue,
            readySound: ReadySound.tink.rawValue,
            PopupStyle.key: PopupStyle.planet.rawValue,
            PlanetTint.key: PlanetTint.white.rawValue,
            PlanetPosition.key: PlanetPosition.right.rawValue,
            PanelBackground.key: PanelBackground.solid.rawValue,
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
        // Several trigger keys can be on at once. Someone who chose a single key
        // before keeps it; a new user gets a fast key and a careful one.
        if UserDefaults.standard.object(forKey: enabledTriggersKey) == nil {
            UserDefaults.standard.set(
                hadTrigger ? [currentTrigger.rawValue] : [Trigger.fnGlobe.rawValue, Trigger.rightCommand.rawValue],
                forKey: enabledTriggersKey)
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

/// How much of the app underneath shows through the dictation panel.
enum PanelBackground: String, CaseIterable {
    case clear, balanced, solid

    static let key = "panelBackground"
    static let didChange = Notification.Name("H2TPanelBackgroundDidChange")

    static var current: PanelBackground {
        PanelBackground(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .balanced
    }

    var title: String {
        switch self {
        case .clear:    return "Clear · most see-through"
        case .balanced: return "Balanced · easier to read"
        case .solid:    return "Solid · not see-through"
        }
    }

    var materialAlpha: CGFloat {
        switch self {
        case .clear:    return 0.45
        case .balanced: return 0.85
        case .solid:    return 1
        }
    }
}

/// macOS opens the emoji picker or switches keyboard on a bare 🌐 press, which
/// would fire each time the key is used to dictate.
enum GlobeKey {
    private static let domain = "com.apple.HIToolbox" as CFString
    private static let key = "AppleFnUsageType" as CFString

    static var isQuiet: Bool {
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue(key, domain) as? Int) == 0
    }

    /// Same as System Settings ▸ Keyboard ▸ "Press 🌐 key to: Do Nothing".
    static func silence() {
        CFPreferencesSetAppValue(key, 0 as CFNumber, domain)
        CFPreferencesAppSynchronize(domain)
    }
}
