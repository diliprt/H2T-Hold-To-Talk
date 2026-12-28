import Foundation

/// Speculative execution, never speculative insertion. Only a result whose
/// complete input still matches the authoritative transcript can be reused.
/// A separate final lane keeps stale drafts off the release-to-insertion path.
final class ParallelCleanup {
    typealias Cancel = () -> Void
    typealias Submit = (String, RefinementMode, RefinementProvider, RefinementLane, CleanupModel,
                        @escaping (RefinementOutcome) -> Void) -> Cancel
    private struct Draft {
        let id: UUID
        let input: String
        let prompt: String
        var result: RefinementOutcome?
    }
    var onEvent: ((String) -> Void)?
    private let submit: Submit
    private let debounce: TimeInterval
    private let maximumDrafts: Int
    private var generation = 0
    private var mode = RefinementMode.raw
    private var provider = RefinementProvider.claude
    private var model = CleanupModel.haiku
    private var recording = false
    private var latest = ""
    private var latestChangedAt = Date.distantPast
    private var draft: Draft?
    private var cancelDraft: Cancel?
    private var cancelFinal: Cancel?
    private var scheduled: DispatchWorkItem?
    private var count = 0
    private var finalInput: String?
    private var finalCompletion: ((RefinementOutcome) -> Void)?
    private var finalReceivedAt: Date?

    init(debounce: TimeInterval = 0.35, maximumDrafts: Int = 4, submit: Submit? = nil) {
        self.debounce = debounce
        self.maximumDrafts = maximumDrafts
        self.submit = submit ?? { text, mode, provider, lane, model, completion in
            let task = CLIRefiner.refine(text, mode: mode, provider: provider, lane: lane, model: model,
                                         completion: completion)
            return { task?.cancel() }
        }
    }

    func begin(mode: RefinementMode, provider: RefinementProvider, model: CleanupModel = .haiku) {
        dispatchPrecondition(condition: .onQueue(.main))
        cancel()
        self.mode = mode
        self.provider = provider
        self.model = model
        recording = true
        count = 0
        event("begin")
    }

    func update(_ preview: String) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard recording, mode.usesCLI else { return }
        let text = preview.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != latest else { return }
        latest = text
        latestChangedAt = Date()
        schedule()
    }

    func finish(_ authoritative: String, completion: @escaping (RefinementOutcome) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard recording else { return }
        recording = false
        scheduled?.cancel(); scheduled = nil
        finalReceivedAt = Date()
        finalInput = authoritative
        finalCompletion = completion
        guard mode.usesCLI else {
            deliver(RefinementOutcome(text: authoritative, didRefine: false, message: nil)); return
        }
        if let draft, matches(draft, authoritative) {
            if let result = draft.result {
                if result.didRefine {
                    event("ready_hit")
                    deliver(CLIRefiner.validatedOutcome(original: authoritative, candidate: result.text,
                                                        mode: mode, provider: provider))
                } else { startFinal() }
            } else { event("inflight_hit") }
        } else {
            if let draft {
                let trimmed = authoritative.trimmingCharacters(in: .whitespacesAndNewlines)
                event("revised_input " + (draft.input == trimmed
                    ? "kind=prompt" : Self.mismatchSummary(draft: draft.input, final: trimmed)))
            } else { event("no_draft") }
            // Keep a stale draft on its own lane, allowing it to finish without
            // destroying the warm process. Its callback can never deliver it.
            startFinal()
        }
    }

    func cancel() {
        generation += 1
        scheduled?.cancel(); scheduled = nil
        cancelDraft?(); cancelDraft = nil
        cancelFinal?(); cancelFinal = nil
        recording = false
        latest = ""; draft = nil; finalInput = nil; finalCompletion = nil; finalReceivedAt = nil
    }

    private func schedule() {
        scheduled?.cancel()
        guard recording, count < maximumDrafts, latest.count >= 24, latest.count <= 4000,
              draft?.result != nil || draft == nil,
              draft?.input != latest else { return }
        let expected = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == expected, self.recording else { return }
            self.startDraft()
        }
        scheduled = work
        let remaining = max(0, debounce - Date().timeIntervalSince(latestChangedAt))
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }

    private func startDraft() {
        guard recording, count < maximumDrafts, !latest.isEmpty else { return }
        let expected = generation
        let id = UUID()
        let text = latest
        draft = Draft(id: id, input: text, prompt: CLIRefiner.prompt(mode: mode, transcript: text))
        count += 1
        event("draft_submitted")
        cancelDraft = submit(text, mode, provider, .preview, model) { [weak self] result in
            guard let self, self.generation == expected, self.draft?.id == id else { return }
            self.cancelDraft = nil
            self.draft?.result = result
            self.event(result.didRefine ? "draft_completed" : "draft_failed")
            if let final = self.finalInput, let draft = self.draft, self.matches(draft, final),
               self.cancelFinal == nil, self.finalCompletion != nil {
                if result.didRefine {
                    self.deliver(CLIRefiner.validatedOutcome(original: final, candidate: result.text,
                                                           mode: self.mode, provider: self.provider))
                } else { self.startFinal() }
            } else if self.recording { self.schedule() }
        }
    }

    /// Word-level shape of a draft/final mismatch for the log: counts and a
    /// category only, never the words themselves.
    static func mismatchSummary(draft: String, final: String) -> String {
        func words(_ text: String) -> [String] {
            text.lowercased().split(whereSeparator: { $0.isWhitespace })
                .map { $0.filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty }
        }
        let draftWords = words(draft), finalWords = words(final)
        let common = zip(draftWords, finalWords).prefix(while: { $0 == $1 }).count
        let kind: String
        if draftWords == finalWords { kind = "case_punct" }
        else if common == draftWords.count { kind = "draft_short" }
        else if common == finalWords.count { kind = "draft_long" }
        else { kind = "words" }
        return "kind=\(kind) draft_words=\(draftWords.count) final_words=\(finalWords.count) common=\(common)"
    }

    private func matches(_ draft: Draft, _ final: String) -> Bool {
        // Preserve case, punctuation, numbers, negation and interior whitespace.
        // This also rejects clipped TUI text and changed dictionary instructions.
        draft.input == final.trimmingCharacters(in: .whitespacesAndNewlines)
            && draft.prompt == CLIRefiner.prompt(mode: mode, transcript: final.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func startFinal() {
        guard let final = finalInput, finalCompletion != nil, cancelFinal == nil else { return }
        let expected = generation
        event("final_submitted")
        cancelFinal = submit(final, mode, provider, .final, model) { [weak self] result in
            guard let self, self.generation == expected, self.finalCompletion != nil else { return }
            self.cancelFinal = nil
            self.deliver(result)
        }
    }

    private func deliver(_ result: RefinementOutcome) {
        guard let completion = finalCompletion else { return }
        finalCompletion = nil
        finalInput = nil
        event(result.didRefine ? "delivered_refined" : "delivered_raw")
        completion(result)
    }

    private func event(_ phase: String) {
        let elapsed: Double = finalReceivedAt.map { Date().timeIntervalSince($0) } ?? -1.0
        onEvent?(String(format: "parallel_cleanup phase=%@ drafts=%d after_final=%.3fs", phase, count,
                        elapsed))
    }
}
