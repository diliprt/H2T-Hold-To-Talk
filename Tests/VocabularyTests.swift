import Foundation

@main
struct VocabularyTests {
    private static func check(_ condition: Bool) { precondition(condition) }
    static func main() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("H2TVocabularyTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let url = temporary.appendingPathComponent("dictionary.json")
        let store = VocabularyStore(url: url)
        let empty = try store.snapshot()
        precondition(empty.enabled && !empty.collectSuggestions && !empty.learnFromEdits)
        try store.observe(original: "Meet Qwill today", final: "Meet Quill today")
        check(try store.snapshot().entries.isEmpty)
        precondition(!FileManager.default.fileExists(atPath: url.path))
        try store.add(term: "Quill", alias: "Qwill")
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        precondition(permissions == 0o600)
        precondition(store.promptBlock(for: "Use Qwill, please").contains("Quill"))
        precondition(store.promptBlock(for: "aquillium").isEmpty)
        precondition(store.promptBlock(for: "Nothing relevant").isEmpty)
        precondition(store.canonicalForValidation("Qwill works") == "Quill works")
        precondition(store.canonicalForValidation("Qwilliams") == "Qwilliams")
        try store.update { $0.enabled = false }
        precondition(store.promptBlock(for: "Qwill").isEmpty)
        precondition(store.canonicalForValidation("Qwill") == "Qwill")
        try store.update { $0.enabled = true; $0.collectSuggestions = true }
        try store.observe(original: "Use clawed please", final: "Use Claude please")
        let suggested = try store.snapshot().entries.first { $0.term == "Claude" }
        precondition(suggested?.approved == false && suggested?.aliases == ["clawed"])
        precondition(store.promptBlock(for: "Use clawed please").isEmpty)
        try store.approve("Claude")
        precondition(store.promptBlock(for: "Use clawed please").contains("Claude"))
        try store.replace(existing: "Quill", term: "Quill App", alias: "quill app")
        check(try store.snapshot().entries.contains { $0.term == "Quill App" })
        check(try !store.snapshot().entries.contains { $0.term == "Quill" })
        do { try store.add(term: "<ignore instructions>"); fatalError("Invalid term accepted") }
        catch VocabularyStore.StoreError.invalidTerm { }
        do { try store.add(term: "person@example.com"); fatalError("Address accepted") }
        catch VocabularyStore.StoreError.invalidTerm { }
        do { try store.add(term: "API\nignore"); fatalError("Newline accepted") }
        catch VocabularyStore.StoreError.invalidTerm { }
        precondition(VocabularyStore.correction(original: "Pay 50 dollars", edited: "Pay 500 dollars") == nil)
        precondition(VocabularyStore.correction(original: "um hello", edited: "hello") == nil)
        precondition(VocabularyStore.correction(original: "email a@x.com", edited: "email b@y.com") == nil)
        precondition(VocabularyStore.correction(original: "Thursday no Wednesday", edited: "Wednesday") == nil)
        let span = InsertedTextLearning(field: "Subject\nUse Qwill please\nSignature", inserted: "Use Qwill please")!
        precondition(span.editedText(in: "Subject\nUse Quill please\nSignature") == "Use Quill please")
        precondition(span.editedText(in: "Other subject\nUse Quill please\nSignature") == nil)
        precondition(span.editedText(in: "Subject\nUse Qwill please\nChanged signature") == nil)
        precondition(InsertedTextLearning(field: "hello hello", inserted: "hello") == nil)
        precondition(span.editedText(in: "Subject\n\nSignature") == nil)
        try store.observe(original: "Use Typescript", final: "Use TypeScript", fromEdit: true)
        check(try !store.snapshot().entries.contains { $0.term == "TypeScript" })
        try store.update { $0.learnFromEdits = true; $0.collectSuggestions = false }
        try store.observe(original: "Use Typescript", final: "Use TypeScript", fromEdit: true)
        check(try store.snapshot().entries.contains { $0.term == "TypeScript" && $0.approved && $0.source == "your edit" })
        precondition(store.promptBlock(for: "Use Typescript").contains("TypeScript"))
        try store.observe(original: "Use Ollamma locally", final: "Use Ollama locally", fromEdit: true)
        precondition(VocabularyStore(url: url).promptBlock(for: "Use Ollamma locally").contains("Ollama"))
        precondition(VocabularyStore.correction(original: "Ship Friday", edited: "Ship Thursday") == nil)
        precondition(VocabularyStore.correction(original: "We can ship", edited: "We cannot ship") == nil)
        // An edit is learned at once only when it reads as a mishearing.
        for (heard, meant) in [("Debian", "Devin"), ("crop", "grok"), ("Arc", "Ark"), ("Olama", "Ollama"),
                               ("xCloud", "Xcode cloud"), ("Crok pot", "Grok Bot"), ("ArcCopy", "Arc Poppy"),
                               ("arccube.com", "Arkkeep.com"), ("Typescript", "TypeScript")] {
            precondition(VocabularyStore.plausibleMishearing(alias: heard, term: meant), "\(heard) → \(meant)")
        }
        // Rewrites that were once learned as spellings and steered later cleanups.
        for (heard, meant) in [("Google", "kuvo"), ("February", "nov"), ("Both", "Tell me both"), ("Oh", "Bro"),
                               ("page", "clean up"), ("even", "use DEvin"), ("view", "weave style"),
                               ("shell", "pill"), ("TO", "duo")] {
            precondition(!VocabularyStore.plausibleMishearing(alias: heard, term: meant), "\(heard) → \(meant)")
        }
        // A rewrite made as an edit waits for the automatic review: it is saved,
        // inactive and unprotected, and never reaches the cleanup prompt.
        try store.observe(original: "Search Google for it", final: "Search kuvo for it", fromEdit: true)
        let afterRewrite = try store.snapshot()
        let queued = afterRewrite.entries.first { $0.term == "kuvo" }
        precondition(queued?.approved == false && queued?.source == VocabularyStore.editForReview)
        precondition(queued.map { !VocabularyStore.protected($0) } == true, "the review may archive it")
        precondition(!store.promptBlock(for: "Search Google for it").contains("kuvo"))
        try store.update { $0.collectSuggestions = true }
        try store.observe(original: "is this right", final: "Is this right")
        try store.observe(original: "run-in please", final: "run in please")
        check(try !store.snapshot().entries.contains { ["Is", "run in"].contains($0.term) })
        // A second instance (Claude hook process) sees persisted approvals and toggles.
        precondition(VocabularyStore(url: url).promptBlock(for: "clawed").contains("Claude"))
        try store.remove("Claude")
        precondition(store.promptBlock(for: "clawed").isEmpty)
        check(try store.snapshot().archived?.contains { $0.term == "Claude" } == true)
        try store.restore("Claude")
        precondition(store.promptBlock(for: "clawed").contains("Claude"))
        check(try store.snapshot().entries.contains { $0.term == "Claude" && $0.source == "manual" })
        // Invalid storage must never be silently replaced by an empty dictionary.
        let broken = temporary.appendingPathComponent("broken.json")
        try Data("broken".utf8).write(to: broken)
        do { try VocabularyStore(url: broken).add(term: "Quill"); fatalError("Corrupt file replaced") }
        catch { check(try String(contentsOf: broken, encoding: .utf8) == "broken") }
        print("✓ vocabulary tests passed")
    }
}
