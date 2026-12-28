import Cocoa
import ApplicationServices

/// AppKit-only menu boundary; storage/prompt/learning logic stays UI-independent.
final class VocabularyMenu: NSObject {
    var onDisableEditLearning: (() -> Void)?
    var onDisableAutomaticReview: (() -> Void)?
    var onReviewNow: (() -> Void)?

    func makeItem() -> NSMenuItem {
        let root = NSMenuItem(title: "Personal dictionary", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        root.submenu = menu
        guard let document = try? VocabularyStore.shared.snapshot() else {
            let error = NSMenuItem(title: "Dictionary unreadable — file left unchanged", action: nil, keyEquivalent: "")
            error.isEnabled = false
            menu.addItem(error)
            return root
        }
        add("Use learned spellings during cleanup", to: menu, action: #selector(toggleEnabled), state: document.enabled)
        add("Discover vocabulary from dictation", to: menu,
            action: #selector(toggleSuggestions), state: document.collectSuggestions)
        add("Learn my corrections automatically", to: menu,
            action: #selector(toggleEdits), state: document.learnFromEdits)
        add("AI dictionary maintenance", to: menu, action: #selector(toggleAutomaticReview), state: document.automaticReview != false)
        add("Clean dictionary now", to: menu, action: #selector(reviewNow))
        menu.items.last?.isEnabled = document.enabled && document.automaticReview != false
        menu.addItem(.separator())
        add("Add preferred spelling…", to: menu, action: #selector(addTerm))
        add("Add standard AI / developer terms", to: menu, action: #selector(addSeed))
        let pending = document.entries.filter { !$0.approved }.sorted { $0.term < $1.term }
        let approved = document.entries.filter { $0.approved }.sorted { $0.term < $1.term }
        if !pending.isEmpty {
            let item = NSMenuItem(title: "Discovered terms (\(pending.count)) · auto-reviewed", action: nil, keyEquivalent: "")
            let suggestions = NSMenu()
            for entry in pending {
                let label = entry.term + (entry.aliases.isEmpty ? "" : " ← " + entry.aliases.joined(separator: ", "))
                let entryItem = NSMenuItem(title: label, action: nil, keyEquivalent: "")
                entryItem.toolTip = "Discovered from \(entry.source). AI review activates credible terms; uncertain terms wait automatically."
                let actions = NSMenu()
                add("Use and protect spelling", to: actions, action: #selector(approve(_:)), represented: entry.term)
                add("Dismiss suggestion", to: actions, action: #selector(remove(_:)), represented: entry.term)
                entryItem.submenu = actions
                suggestions.addItem(entryItem)
            }
            item.submenu = suggestions
            menu.addItem(item)
        }
        if !approved.isEmpty {
            let item = NSMenuItem(title: "Active spellings (\(approved.count))", action: nil, keyEquivalent: "")
            let terms = NSMenu()
            for entry in approved {
                let child = NSMenuItem(title: entry.term, action: nil, keyEquivalent: "")
                child.toolTip = entry.aliases.isEmpty ? "Preferred spelling" : "Mishearings: " + entry.aliases.joined(separator: ", ")
                let actions = NSMenu()
                add("Edit spelling / alias…", to: actions, action: #selector(edit(_:)), represented: entry.term)
                add("Remove term", to: actions, action: #selector(remove(_:)), represented: entry.term)
                child.submenu = actions
                terms.addItem(child)
            }
            item.submenu = terms
            menu.addItem(item)
        }
        if let archived = document.archived, !archived.isEmpty {
            let item = NSMenuItem(title: "Removed noise (\(archived.count)) · restore", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for entry in archived.sorted(by: { $0.term < $1.term }) {
                add("Restore \(entry.term)", to: submenu, action: #selector(restore(_:)), represented: entry.term)
            }
            item.submenu = submenu
            menu.addItem(item)
        }
        let cadence = NSMenuItem(title: "After delivery · 10 dictations / 30 min minimum", action: nil, keyEquivalent: "")
        cadence.isEnabled = false
        menu.addItem(cadence)
        if let reviewed = document.lastReviewSuccess {
            let status = NSMenuItem(title: "Last AI review · \(DateFormatter.localizedString(from: reviewed, dateStyle: .short, timeStyle: .short))", action: nil, keyEquivalent: "")
            status.isEnabled = false
            menu.addItem(status)
        }
        let note = NSMenuItem(title: "Raw mode stays unchanged · no local AI", action: nil, keyEquivalent: "")
        note.isEnabled = false
        menu.addItem(.separator())
        menu.addItem(note)
        return root
    }

    private func add(_ title: String, to menu: NSMenu, action: Selector,
                     state: Bool? = nil, represented: String? = nil) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = represented
        if let state { item.state = state ? .on : .off }
        menu.addItem(item)
    }

    private func perform(_ operation: () throws -> Void) {
        do { try operation() }
        catch {
            let alert = NSAlert()
            alert.messageText = "Could not update the dictionary"
            alert.informativeText = "Use a name or short term (2–60 characters), not a sentence, URL or email address. If the file is damaged or full, it is left unchanged."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func toggleEnabled() {
        perform { try VocabularyStore.shared.update { $0.enabled.toggle() } }
        if (try? VocabularyStore.shared.snapshot())?.enabled == false { onDisableAutomaticReview?() }
    }
    @objc private func toggleSuggestions() {
        perform { try VocabularyStore.shared.update { $0.collectSuggestions.toggle() } }
    }
    @objc private func toggleEdits() {
        guard let document = try? VocabularyStore.shared.snapshot() else { return }
        if !document.learnFromEdits {
            let alert = NSAlert()
            alert.messageText = "Learn from corrections after insertion?"
            alert.informativeText = "For up to 30 seconds after insertion, H2T reads the same Accessibility-readable field. Short spelling corrections become active automatically and guide future CLI cleanup. No manual approval is needed. Surrounding text is not saved or sent; secure or unreadable fields are skipped."
            alert.addButton(withTitle: "Enable")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        perform { try VocabularyStore.shared.update { $0.learnFromEdits.toggle() } }
        if document.learnFromEdits { onDisableEditLearning?() }
    }
    @objc private func toggleAutomaticReview() {
        perform { try VocabularyStore.shared.update { $0.automaticReview = !($0.automaticReview != false) } }
        if (try? VocabularyStore.shared.snapshot())?.automaticReview == false { onDisableAutomaticReview?() }
    }
    @objc private func reviewNow() { onReviewNow?() }
    @objc private func restore(_ sender: NSMenuItem) {
        guard let term = sender.representedObject as? String else { return }
        perform { try VocabularyStore.shared.restore(term) }
    }
    @objc private func addTerm() { editTerm(nil) }
    @objc private func edit(_ sender: NSMenuItem) { editTerm(sender.representedObject as? String) }

    private func editTerm(_ existing: String?) {
        let entry = (try? VocabularyStore.shared.snapshot())?.entries.first { $0.term == existing }
        let alert = NSAlert()
        alert.messageText = existing == nil ? "Add preferred spelling" : "Edit preferred spelling"
        alert.informativeText = "Approved terms guide Claude, Codex or Grok cleanup when a matching term or alias appears. They do not alter Raw mode."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        let term = NSTextField(string: entry?.term ?? "")
        term.placeholderString = "Preferred spelling (e.g. H2T)"
        term.setAccessibilityLabel("Preferred spelling")
        let alias = NSTextField(string: entry?.aliases.first ?? "")
        alias.placeholderString = "Often transcribed as (optional)"
        alias.setAccessibilityLabel("Misheard spelling")
        for field in [term, alias] {
            field.frame.size = NSSize(width: 340, height: 24)
            field.widthAnchor.constraint(equalToConstant: 340).isActive = true
            stack.addArrangedSubview(field)
        }
        stack.frame = NSRect(x: 0, y: 0, width: 340, height: 60)
        alert.accessoryView = stack
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = term
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        perform {
            let preferred = term.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let mishearing = alias.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let existing {
                try VocabularyStore.shared.replace(existing: existing, term: preferred, alias: mishearing)
            } else {
                try VocabularyStore.shared.add(term: preferred, alias: mishearing)
            }
        }
    }

    @objc private func approve(_ sender: NSMenuItem) {
        guard let term = sender.representedObject as? String else { return }
        perform { try VocabularyStore.shared.approve(term) }
    }
    @objc private func remove(_ sender: NSMenuItem) {
        guard let term = sender.representedObject as? String else { return }
        perform { try VocabularyStore.shared.remove(term) }
    }
    @objc private func addSeed() {
        perform {
            for term in ["H2T", "Claude Code", "Codex", "Grok", "GitHub", "SwiftUI", "AppKit", "TypeScript"] {
                try VocabularyStore.shared.add(term: term)
            }
        }
    }
}

/// Bounded, opt-in, same-element watcher. Never follows focus into another app.
final class PostInsertEditWatcher {
    private let readValue: (AXUIElement) -> String?
    private let interval: TimeInterval
    private var timer: Timer?
    private var generation = 0
    private var learning: InsertedTextLearning?
    private var lastValue: String?
    private var stableTicks = 0

    init(readValue: ((AXUIElement) -> String?)? = nil, interval: TimeInterval = 0.5) {
        self.readValue = readValue ?? Self.read
        self.interval = interval
    }

    static func target() -> AXUIElement? {
        guard (try? VocabularyStore.shared.snapshot())?.learnFromEdits == true else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        let element = ref as! AXUIElement
        var subrole: CFTypeRef?
        _ = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        guard subrole as? String != "AXSecureTextField" else { return nil }
        // Bound AX communication so optional learning cannot block insertion.
        AXUIElementSetMessagingTimeout(element, 0.05)
        return element
    }

    private static func read(_ element: AXUIElement) -> String? {
        guard let current = target(), CFEqual(current, element) else { return nil }
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &ref) == .success,
              let value = ref as? String, value.count <= 30_000 else { return nil }
        return value
    }

    func cancel() {
        generation += 1
        timer?.invalidate()
        timer = nil
        learning = nil
        lastValue = nil
        stableTicks = 0
    }

    func start(inserted: String, target: AXUIElement?) {
        cancel()
        guard let target else { return }
        let expected = generation
        var ticks = 0
        // No synchronous AX read or wait on the delivery path.
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self, self.generation == expected else { return }
            ticks += 1
            guard ticks <= 60, let value = self.readValue(target) else { self.cancel(); return }
            if self.learning == nil {
                self.learning = InsertedTextLearning(field: value, inserted: inserted)
                if self.learning == nil, ticks >= 4 { self.cancel() }
                return
            }
            guard let learning = self.learning else { return }
            if value == self.lastValue { self.stableTicks += 1 }
            else { self.stableTicks = 0; self.lastValue = value }
            guard self.stableTicks >= 3, let edited = learning.editedText(in: value) else { return }
            self.cancel()
            do {
                let count = try VocabularyStore.shared.observe(original: inserted, final: edited, fromEdit: true)
                Log.write("dictionary: post-insertion edit checked learned=\(count)")
            } catch { Log.write("dictionary: could not save correction suggestion") }
        }
    }
}
