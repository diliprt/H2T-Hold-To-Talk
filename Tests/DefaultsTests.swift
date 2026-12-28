import Foundation

/// Hotkey.swift logs through the app; a test needs only the name.
enum Log { static func write(_ line: String) {} }

/// What a new user starts with. The settings live in this test's own domain.
@main
struct DefaultsTests {
    static func main() {
        let domain = ProcessInfo.processInfo.processName
        let store = UserDefaults.standard
        store.removePersistentDomain(forName: domain)
        defer { store.removePersistentDomain(forName: domain) }

        Defaults.register()
        precondition(Defaults.enabledTriggers == [.rightCommand, .fnGlobe] || Defaults.enabledTriggers == [.fnGlobe, .rightCommand])
        precondition(Defaults.currentTriggerBehavior == .holdToTalk)
        precondition(Defaults.cleanupModel(for: .fnGlobe) == .haiku)
        precondition(Defaults.cleanupModel(for: .rightCommand) == .sonnet)
        precondition(Defaults.currentRefinementMode == .polish)
        precondition(Defaults.currentRefinementProvider == .claude)
        precondition(Defaults.bool(Defaults.pasteFirst) && Defaults.bool(Defaults.haptics))
        precondition(!Defaults.bool(Defaults.parallelCleanupEnabled) && !Defaults.bool(Defaults.cornerButton))
        precondition(PopupStyle.current == .planet && PlanetTint.current == .white)
        precondition(PlanetPosition.current == .right && PanelBackground.current == .solid)

        // Changing one key's model must not lose the other's.
        Defaults.setCleanupModel(.sonnet, for: .fnGlobe)
        precondition(Defaults.cleanupModel(for: .rightCommand) == .sonnet)

        // Someone who already chose a key keeps only that one.
        store.removePersistentDomain(forName: domain)
        store.set(Trigger.control.rawValue, forKey: Defaults.trigger)
        Defaults.register()
        precondition(Defaults.enabledTriggers == [.control])
        print("✓ new-user defaults")
    }
}
