import Foundation
import Darwin

@main struct VocabularyMaintenanceTests {
    static func main() throws {
        if CommandLine.arguments.contains("-p") { fakeCLI(); return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("H2TMaintenanceTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = VocabularyStore(url: directory.appendingPathComponent("dictionary.json"))
        func seed() throws {
            try store.update {
                $0 = VocabularyStore.Document()
                $0.learnFromEdits = true; $0.collectSuggestions = true
                $0.entries = [
                    .init(term: "Ollama", aliases: ["Ollamma"], approved: false, source: "your edit"),
                    .init(term: "Whenever", aliases: [], approved: false, source: "dictation/cleanup"),
                    .init(term: "Is", aliases: ["is"], approved: false, source: "dictation/cleanup"),
                    .init(term: "Claude", aliases: [], approved: false, source: "dictation/cleanup"),
                    .init(term: "Olamung", aliases: [], approved: false, source: "dictation/cleanup"),
                    .init(term: "Ollamma", aliases: [], approved: false, source: "dictation/cleanup"),
                    .init(term: "TypeScript", aliases: [], approved: false, source: "dictation/cleanup")
                ]
            }
        }
        try seed()
        precondition(tryValue { try store.prepareAutomaticLearning() } == 1)
        precondition(store.promptBlock(for: "Use Ollamma").contains("Ollama"))
        var state = try store.snapshot()
        precondition(state.archived?.count == 3 && state.entries.count == 4)
        let now = Date()
        let batch = try store.reserveReview(now: now)!
        precondition(batch.count == 3 && !batch.contains { $0.term == "Ollama" })
        precondition(tryValue { try store.reserveReview(now: now) } == nil, "Rate limit persists without waiting for success")
        for _ in 0..<10 { try store.recordDictation() }
        precondition(tryValue { try store.reserveReview(now: now.addingTimeInterval(1799)) } == nil)
        precondition(tryValue { try store.reserveReview(now: now.addingTimeInterval(1801)) } != nil)

        for invalid in ["not JSON", "{\"decisions\":[]}", "{\"decisions\":[{\"id\":99,\"action\":\"noise\"}]}",
                        "{\"decisions\":[{\"id\":0,\"action\":\"noise\"},{\"id\":0,\"action\":\"keep\"},{\"id\":2,\"action\":\"keep\"}]}"] {
            let before = try Data(contentsOf: store.url)
            do { _ = try store.applyReview(invalid, batch: batch); fatalError("Invalid review accepted") }
            catch { precondition(tryValue { try Data(contentsOf: store.url) } == before) }
        }
        // User's edit/restore wins over a stale review snapshot.
        try store.add(term: "Claude", alias: "Clawed")
        let decisions = batch.enumerated().map { ["id": $0.offset, "action": $0.element.term == "TypeScript" ? "keep" : "noise"] as [String: Any] }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: ["decisions": decisions]), as: UTF8.self)
        _ = try store.applyReview("```json\n" + json + "\n```", batch: batch)
        precondition(VocabularyStore.decodeReview("Here is JSON: " + json) == nil)
        state = try store.snapshot()
        precondition(state.entries.contains { $0.term == "Claude" && $0.source == "manual" })
        precondition(state.entries.contains { $0.term == "Ollama" && $0.approved })
        precondition(state.entries.contains { $0.term == "TypeScript" && $0.approved && $0.source == "automatic review" })
        precondition(state.archived?.contains { $0.term == "Olamung" } == true)
        try store.restore("Olamung")
        precondition(tryValue { try store.snapshot() }.entries.contains { $0.term == "Olamung" && $0.source == "manual" })
        try store.update { $0.automaticReview = false }
        precondition(tryValue { try store.reserveReview(force: true) } == nil)
        // Even forged valid decisions cannot remove protected user edits.
        let protectedEntry = state.entries.first { $0.term == "Ollama" }!
        try store.update { $0.automaticReview = true }
        _ = try store.applyReview("{\"decisions\":[{\"id\":0,\"action\":\"noise\"}]}", batch: [protectedEntry])
        precondition(store.promptBlock(for: "Ollamma").contains("Ollama"))

        try seed(); _ = try store.prepareAutomaticLearning()
        var calls = 0
        var callback: ((String?) -> Void)?
        var cancelled = 0
        let coordinator = VocabularyMaintenance(store: store, delay: 0.02) { _, _, done in
            calls += 1; callback = done
            return { cancelled += 1 }
        }
        coordinator.afterDelivery(provider: .claude, isIdle: { true })
        coordinator.cancel(); spin(0.08)
        precondition(calls == 0, "New dictation cancels queued review")
        coordinator.afterDelivery(provider: .claude, isIdle: { false }, force: true); spin(0.08)
        precondition(calls == 0, "Never submit while recording/finalising")
        coordinator.afterDelivery(provider: .claude, isIdle: { true }, force: true); spin(0.2)
        precondition(calls == 1)
        coordinator.cancel()
        let before = try Data(contentsOf: store.url)
        callback?(json); spin(0.05)
        precondition(cancelled == 1 && tryValue { try Data(contentsOf: store.url) } == before, "Cancelled model result cannot alter dictionary")

        // Verify complete one-shot CLI envelopes, errors, deadline and recovery.
        CLIRefiner.executableOverrides[.claude] = Bundle.main.executableURL!
        CLIRefiner.timeoutOverride = 0.2
        defer { CLIRefiner.executableOverrides = [:]; CLIRefiner.timeoutOverride = nil }
        for input in ["success", "failure", "partial", "slow", "success"] {
            var finished = false
            var result: String?
            let task = CLIRefiner.reviewDictionary(input, provider: .claude) { result = $0; finished = true }
            let deadline = Date().addingTimeInterval(2)
            while !finished && Date() < deadline { spin(0.01) }
            precondition(finished)
            precondition((result != nil) == (input == "success"), "Only successful complete responses accepted")
            task.cancel()
        }
        print("✓ automatic learning / maintenance: migration, active hints, noise archive, cadence, strict JSON, stale edits, cancellation, CLI deadline")

        if let index = CommandLine.arguments.firstIndex(of: "--live"), CommandLine.arguments.count > index + 1,
           let provider = RefinementProvider(rawValue: CommandLine.arguments[index + 1]) {
            CLIRefiner.executableOverrides = [:]; CLIRefiner.timeoutOverride = nil
            CLIRefiner.onTimingEvent = { print($0) }
            // Fixed synthetic fixtures, never user field contents or microphone.
            let fixtures: [VocabularyStore.Entry] = [
                .init(term: "Whenever", aliases: [], approved: false, source: "dictation/cleanup"),
                .init(term: "Is", aliases: ["is"], approved: false, source: "dictation/cleanup"),
                .init(term: "Claude", aliases: [], approved: false, source: "dictation/cleanup"),
                .init(term: "TypeScript", aliases: [], approved: false, source: "dictation/cleanup")
            ]
            var finished = false, output: String?
            let start = Date()
            CLIRefiner.reviewDictionary(VocabularyMaintenance.prompt(fixtures), provider: provider) { output = $0; finished = true }
            while !finished && Date().timeIntervalSince(start) < 35 { spin(0.02) }
            guard let output, let parsed = VocabularyStore.decodeReview(output)
            else { fatalError("Live CLI review did not return valid JSON") }
            let actions = Dictionary(uniqueKeysWithValues: parsed.decisions.map { ($0.id, $0.action) })
            precondition(actions[0] == "noise" && actions[1] == "noise" && actions[2] == "keep" && actions[3] == "keep")
            print(String(format: "✓ live dictionary review provider=%@ seconds=%.3f decisions=4 correct=4", provider.rawValue, Date().timeIntervalSince(start)))
        }
    }
    static func tryValue<T>(_ body: () throws -> T) -> T { try! body() }
    static func spin(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    static func fakeCLI() {
        let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        if text.contains("slow") { Thread.sleep(forTimeInterval: 0.5) }
        let subtype = text.contains("failure") ? "error_during_execution" : "success"
        let result: [String: Any] = text.contains("partial") ? ["result": "{\"decisions\":[]}"]
            : ["subtype": subtype, "is_error": subtype != "success", "result": "{\"decisions\":[]}"]
        try! FileHandle.standardOutput.write(contentsOf: JSONSerialization.data(withJSONObject: result))
    }
}
