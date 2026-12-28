import Foundation

/// Where pasted words sit in a field, and what replaces them. Text is only
/// compared here, never logged.
enum SwapPlan {
    /// The UTF-16 range of `payload` when it ends exactly at the caret. Nil
    /// means the field does not show the pasted words there — it reformatted
    /// them, or it reports its text differently — so they must not be swapped.
    static func span(of payload: String, in value: String, caret: Int) -> NSRange? {
        let field = value as NSString
        let length = (payload as NSString).length
        guard length > 0, caret >= length, caret <= field.length else { return nil }
        let range = NSRange(location: caret - length, length: length)
        return field.substring(with: range) == payload ? range : nil
    }

    /// The paste may have added a leading space to separate the dictation from
    /// what was already in the field. The cleaned text keeps it.
    static func payload(cleaned: String, rawPayload: String, raw: String) -> String {
        guard rawPayload.hasSuffix(raw) else { return cleaned }
        return String(rawPayload.dropLast(raw.count)) + cleaned
    }

    /// The field's text once the swap has landed.
    static func expected(after swap: String, of span: NSRange, in value: String) -> String {
        (value as NSString).replacingCharacters(in: span, with: swap)
    }
}

/// Per-app record for pasting first. An app starts unproven and behaves as
/// before. A read-only check after a normal delivery proves it; from then on
/// its dictations always paste first.
///
/// The record counts swaps in a row that the app got in the way of. It is kept
/// for the log only. A missed swap leaves the words as spoken, with the tidied
/// text one shortcut away, and never turns pasting first off: an earlier limit
/// of two misses locked the owner's most-used app out for good after 65 good
/// swaps (owner decision, 2026-11-27).
enum SwapTrust {
    static func allowsPasteFirst(_ record: Int?) -> Bool {
        record != nil
    }

    static func afterProbe(_ record: Int?, passed: Bool) -> Int? {
        record ?? (passed ? 0 : nil)
    }

    /// Typing, sending or clicking away before the cleaned text arrives is the
    /// user's choice, not a sign that the app cannot swap safely. Only a swap
    /// the app itself got in the way of counts against it.
    static func countsAgainstApp(reason: String) -> Bool {
        reason != "edited" && reason != "focus_moved"
    }

    static func afterSwap(_ record: Int?, done: Bool) -> Int {
        done ? 0 : (record ?? 0) + 1
    }
}

/// Paste the transcript as spoken, then replace it with the cleaned text.
///
/// Only the order of events lives here; pasting and reading the field are
/// injected. The rules: one piece of text reaches the field per step, cleaned
/// text never lands beside raw text, and a cancelled or older dictation can
/// never paste into a newer one.
final class PasteThenTidy {
    enum Ending: Equatable {
        /// Nothing was pasted early. Deliver this text the usual way.
        case single(String)
        /// The raw words are in the field and are the final text.
        case unchanged(String)
        /// The cleaned text replaced the raw words.
        case swapped(String)
        /// The raw words stay in the field; `final` is the cleaned text.
        case kept(final: String, reason: String)
    }

    struct Hooks {
        /// Pastes the raw words. `stillWanted` turns false once cleanup has
        /// arrived first; the paste must then be dropped. Reports the text
        /// that went in, or nil when nothing was pasted.
        var pasteRaw: (_ raw: String, _ stillWanted: @escaping () -> Bool,
                       _ done: @escaping (String?) -> Void) -> Void
        /// Finds where the pasted text sits. Reports whether it was found.
        var locate: (_ payload: String, _ done: @escaping (Bool) -> Void) -> Void
        /// Replaces the located text. Reports nil, or why it was left alone.
        var swap: (_ payload: String, _ done: @escaping (String?) -> Void) -> Void
    }

    private enum Stage { case idle, pasting, locating, waiting, swapping }

    var onEvent: ((String) -> Void)?
    private let hooks: Hooks
    private var stage = Stage.idle
    private var generation = 0
    private var raw = ""
    private var payload = ""
    private var pasteFailed = false
    private var located = false
    private var cleaned: (text: String, didRefine: Bool)?
    private var finish: ((Ending) -> Void)?

    init(hooks: Hooks) { self.hooks = hooks }

    var isActive: Bool { stage != .idle }

    func begin(raw: String, finish: @escaping (Ending) -> Void) {
        cancel()
        self.raw = raw
        self.finish = finish
        stage = .pasting
        let run = generation
        hooks.pasteRaw(raw, { [weak self] in self?.generation == run && self?.stage == .pasting }) {
            [weak self] payload in
            guard let self, self.generation == run, self.stage == .pasting else { return }
            guard let payload else {
                self.pasteFailed = true
                self.stage = .waiting
                self.event("raw_paste_failed")
                self.resolve()
                return
            }
            self.payload = payload
            self.stage = .locating
            self.event("raw_pasted")
            self.hooks.locate(payload) { [weak self] found in
                guard let self, self.generation == run, self.stage == .locating else { return }
                self.located = found
                self.stage = .waiting
                self.event(found ? "located" : "not_found")
                self.resolve()
            }
        }
    }

    func cleanupFinished(text: String, didRefine: Bool) {
        guard stage != .idle, cleaned == nil else { return }
        cleaned = (text, didRefine)
        switch stage {
        case .pasting:
            // The raw paste has not been posted and `stillWanted` is now
            // false, so the cleaned text goes in on its own.
            end(.single(text), "cleanup_first")
        case .waiting:
            resolve()
        case .locating, .swapping, .idle:
            break
        }
    }

    /// Stops everything. True when the raw words are already in the field.
    @discardableResult
    func cancel() -> Bool {
        let pasted = stage == .locating || stage == .swapping || (stage == .waiting && !pasteFailed)
        if stage != .idle { event("cancelled") }
        generation += 1
        reset()
        return pasted
    }

    private func resolve() {
        guard stage == .waiting, let cleaned else { return }
        if pasteFailed { return end(.single(cleaned.text), "raw_paste_failed") }
        guard cleaned.didRefine, cleaned.text != raw else { return end(.unchanged(raw), "nothing_to_swap") }
        guard located else { return end(.kept(final: cleaned.text, reason: "not_found"), "not_found") }
        stage = .swapping
        let run = generation
        let text = cleaned.text
        hooks.swap(SwapPlan.payload(cleaned: text, rawPayload: payload, raw: raw)) { [weak self] reason in
            guard let self, self.generation == run, self.stage == .swapping else { return }
            if let reason { self.end(.kept(final: text, reason: reason), reason) }
            else { self.end(.swapped(text), "swapped") }
        }
    }

    private func end(_ ending: Ending, _ detail: String) {
        let finish = self.finish
        let phase: String
        switch ending {
        case .single:    phase = "single reason=\(detail)"
        case .unchanged: phase = "unchanged"
        case .swapped:   phase = "swapped"
        case .kept:      phase = "kept reason=\(detail)"
        }
        event(phase)
        generation += 1
        reset()
        finish?(ending)
    }

    private func reset() {
        stage = .idle
        raw = ""
        payload = ""
        pasteFailed = false
        located = false
        cleaned = nil
        finish = nil
    }

    private func event(_ phase: String) { onEvent?("paste_then_tidy phase=\(phase)") }
}

/// One dictation at a time may be waiting for its cleaned text. The next one
/// can record meanwhile, but its text goes in only after the earlier one has
/// finished or been given up, so the two never write to the field at once.
final class TidyGate {
    private var busy = false
    private var waiter: (() -> Void)?

    var isBusy: Bool { busy }

    func enter() { busy = true }

    /// The earlier dictation is done. Whoever waited goes now, once.
    func leave() {
        guard busy else { return }
        busy = false
        let next = waiter
        waiter = nil
        next?()
    }

    /// Runs `work` now when nothing is pending, otherwise after `leave`. Only
    /// the latest waiter is kept: an older one belongs to a dictation that was
    /// cancelled while it waited.
    func afterCurrent(_ work: @escaping () -> Void) {
        if busy { waiter = work } else { work() }
    }
}
