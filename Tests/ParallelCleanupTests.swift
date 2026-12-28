import Foundation

@main struct ParallelCleanupTests {
    struct Request {
        let input: String
        let lane: RefinementLane
        let completion: (RefinementOutcome) -> Void
    }
    static func main() {
        let savedVocabulary = VocabularyStore.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("H2TParallelTests-\(UUID().uuidString)")
        VocabularyStore.shared = VocabularyStore(url: directory.appendingPathComponent("vocabulary.json"))
        defer {
            VocabularyStore.shared = savedVocabulary
            try? FileManager.default.removeItem(at: directory)
        }
        precondition(ParallelCleanup.mismatchSummary(draft: "um send the proposal", final: "Um, send the proposal.")
                     == "kind=case_punct draft_words=4 final_words=4 common=4")
        precondition(ParallelCleanup.mismatchSummary(draft: "send the", final: "Send the proposal.")
                     .hasPrefix("kind=draft_short"))
        precondition(ParallelCleanup.mismatchSummary(draft: "send the proposal now", final: "Send the proposal.")
                     .hasPrefix("kind=draft_long"))
        precondition(ParallelCleanup.mismatchSummary(draft: "send the proposal", final: "Send a proposal.")
                     == "kind=words draft_words=3 final_words=3 common=1")
        let input = "Um, send the proposal to Alice on Friday."
        let changed = "Um, send the proposal to Alice on Thursday."
        var requests: [Request] = []
        var cancellations = 0
        let pipeline = ParallelCleanup(debounce: 0.01, maximumDrafts: 2) { text, _, _, lane, _, completion in
            requests.append(Request(input: text, lane: lane, completion: completion))
            return { cancellations += 1 }
        }
        func wait() { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        func cleaned(_ text: String) -> RefinementOutcome { RefinementOutcome(text: text, didRefine: true, message: nil) }
        var deliveries: [RefinementOutcome] = []

        pipeline.begin(mode: .clean, provider: .claude)
        pipeline.update(input); wait()
        precondition(requests.count == 1 && requests[0].lane == .preview)
        requests[0].completion(cleaned("Send the proposal to Alice on Friday."))
        precondition(deliveries.isEmpty, "Never insert a preview before final transcript")
        pipeline.finish(input) { deliveries.append($0) }
        precondition(deliveries.count == 1 && deliveries[0].didRefine)
        precondition(requests.count == 1, "Ready exact match saves the final cloud request")

        requests.removeAll(); deliveries.removeAll()
        pipeline.begin(mode: .clean, provider: .claude)
        pipeline.update(input); wait()
        pipeline.finish(input) { deliveries.append($0) }
        precondition(deliveries.isEmpty && requests.count == 1, "In-flight exact match reuses work")
        requests[0].completion(cleaned("Send the proposal to Alice on Friday."))
        precondition(deliveries.count == 1)

        requests.removeAll(); deliveries.removeAll()
        pipeline.begin(mode: .clean, provider: .claude)
        pipeline.update(input); wait()
        pipeline.finish(changed) { deliveries.append($0) }
        precondition(requests.count == 2 && requests[1].lane == .final,
                     "Corrected input immediately uses independent final lane")
        requests[0].completion(cleaned("Send the proposal to Alice on Friday."))
        precondition(deliveries.isEmpty, "Stale draft must not insert the wrong date")
        requests[1].completion(cleaned("Send the proposal to Alice on Thursday."))
        precondition(deliveries.count == 1 && deliveries[0].text.contains("Thursday"))

        requests.removeAll(); deliveries.removeAll()
        pipeline.begin(mode: .clean, provider: .claude)
        pipeline.update(input); wait()
        pipeline.finish(input) { deliveries.append($0) }
        pipeline.cancel()
        requests[0].completion(cleaned("Send the proposal to Alice on Friday."))
        precondition(deliveries.isEmpty && cancellations > 0, "Escape suppresses late completion")

        requests.removeAll(); deliveries.removeAll()
        pipeline.begin(mode: .raw, provider: .claude)
        pipeline.update(input); wait()
        pipeline.finish(input) { deliveries.append($0) }
        precondition(requests.isEmpty && deliveries.first?.text == input && deliveries.first?.didRefine == false)

        requests.removeAll(); deliveries.removeAll()
        pipeline.begin(mode: .clean, provider: .claude)
        pipeline.update(input); wait()
        pipeline.update(changed)
        requests[0].completion(cleaned("Send the proposal to Alice on Friday.")); wait()
        precondition(requests.count == 2 && requests[1].input == changed, "Coalesce to latest snapshot")
        pipeline.update(changed + " Please.")
        requests[1].completion(cleaned("Send the proposal to Alice on Thursday.")); wait()
        precondition(requests.count == 2, "Speculation has a hard request cap")
        pipeline.finish(changed + " Please.") { deliveries.append($0) }
        precondition(requests.count == 3 && requests[2].lane == .final, "Cap never prevents final cleanup")
        pipeline.cancel()

        requests.removeAll(); deliveries.removeAll()
        pipeline.begin(mode: .clean, provider: .claude)
        pipeline.update(input); wait()
        pipeline.finish(input) { deliveries.append($0) }
        requests[0].completion(RefinementOutcome(text: input, didRefine: false, message: "failed"))
        precondition(requests.count == 2 && requests[1].lane == .final, "Failed draft falls back to actual final cleanup")
        pipeline.cancel()

        for revised in [input.lowercased(), input + " Do not send it.", input.replacingOccurrences(of: ".", with: "?"),
                        input.replacingOccurrences(of: "proposal", with: "42 proposals"), String(input.suffix(30))] {
            requests.removeAll(); deliveries.removeAll()
            pipeline.begin(mode: .clean, provider: .claude)
            pipeline.update(input); wait()
            requests[0].completion(cleaned("Send the proposal to Alice on Friday."))
            pipeline.finish(revised) { deliveries.append($0) }
            precondition(deliveries.isEmpty && requests.count == 2 && requests[1].input == revised,
                         "Changed case, punctuation, negation, numbers or truncation cannot reuse a draft")
            pipeline.cancel()
        }

        requests.removeAll(); deliveries.removeAll()
        pipeline.begin(mode: .clean, provider: .claude)
        pipeline.update(input); wait()
        requests[0].completion(cleaned("Send the proposal to Alice on Friday."))
        try! VocabularyStore.shared.add(term: "Alyce", alias: "Alice")
        pipeline.finish(input) { deliveries.append($0) }
        precondition(deliveries.isEmpty && requests.count == 2, "Changed dictionary invalidates a completed draft")
        pipeline.cancel()

        requests.removeAll(); deliveries.removeAll()
        pipeline.begin(mode: .clean, provider: .claude)
        pipeline.update(input); wait()
        let oldCompletion = requests[0].completion
        pipeline.begin(mode: .polish, provider: .codex)
        pipeline.finish(changed) { deliveries.append($0) }
        oldCompletion(cleaned("Send the proposal to Alice on Friday."))
        precondition(deliveries.isEmpty, "Previous session cannot deliver into the next provider/mode")
        requests[1].completion(cleaned("Send the proposal to Alice on Thursday."))
        precondition(deliveries.count == 1)
        pipeline.cancel()
        print("✓ parallel cleanup tests passed: exact reuse, corrections, cancellation, Raw, cap, failure, dictionary and session isolation")
    }
}
