import Foundation

/// Simulated fields only: these tests never touch a real text box or clipboard.
@main
struct PasteThenTidyTests {
    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        print("✓ \(message)")
    }

    /// Records what reached the "field" and lets a test decide when each step answers.
    private final class Field {
        var pasted: [String] = []
        var swaps: [String] = []
        var pendingPaste: (() -> Void)?
        var pendingLocate: ((Bool) -> Void)?
        var pendingSwap: ((String?) -> Void)?
        var pasteResult: String?? = nil          // nil = paste the raw text as given
        var events: [String] = []
        var endings: [PasteThenTidy.Ending] = []

        func make() -> PasteThenTidy {
            let tidy = PasteThenTidy(hooks: .init(
                pasteRaw: { [unowned self] raw, stillWanted, done in
                    self.pendingPaste = {
                        guard stillWanted() else { return }      // a dropped paste never answers
                        let result: String? = self.pasteResult ?? raw
                        if let result { self.pasted.append(result) }
                        done(result)
                    }
                },
                locate: { [unowned self] _, done in self.pendingLocate = done },
                swap: { [unowned self] payload, done in
                    self.pendingSwap = { reason in
                        if reason == nil { self.swaps.append(payload) }
                        done(reason)
                    }
                }))
            tidy.onEvent = { [unowned self] in self.events.append($0) }
            return tidy
        }

        func begin(_ tidy: PasteThenTidy, _ raw: String) {
            tidy.begin(raw: raw) { [unowned self] in self.endings.append($0) }
        }
    }

    static func main() {
        testPlan()
        testTrust()
        testUsualOrder()
        testCleanupBeforeRawPaste()
        testCleanupWhileLocating()
        testNothingToSwap()
        testKeptWhenNotFoundOrRefused()
        testRawPasteFailure()
        testCancelAndStaleCallbacks()
        testGate()
        print("✓ paste-then-tidy tests passed")
    }

    private static func testPlan() {
        expect(SwapPlan.span(of: "um hello", in: "um hello", caret: 8) == NSRange(location: 0, length: 8),
               "pasted words ending at the caret are found")
        expect(SwapPlan.span(of: " hello", in: "Notes: hello", caret: 12) == NSRange(location: 6, length: 6),
               "found after existing text, with the added space")
        expect(SwapPlan.span(of: "hello", in: "hello there", caret: 11) == nil,
               "a caret elsewhere means the field changed")
        expect(SwapPlan.span(of: "hello", in: "hello", caret: 9) == nil, "a caret past the end is refused")
        expect(SwapPlan.span(of: "", in: "hello", caret: 5) == nil, "empty text is never located")
        expect(SwapPlan.span(of: "Hello.", in: "hello", caret: 5) == nil, "reformatted text is not a match")
        expect(SwapPlan.span(of: "go 🚀 now", in: "x go 🚀 now", caret: 11) == NSRange(location: 2, length: 9),
               "offsets count UTF-16 units, as Accessibility does")
        expect(SwapPlan.payload(cleaned: "Hello.", rawPayload: " um hello", raw: "um hello") == " Hello.",
               "the cleaned text keeps the added leading space")
        expect(SwapPlan.payload(cleaned: "Hello.", rawPayload: "um hello", raw: "um hello") == "Hello.",
               "no space is invented")
        expect(SwapPlan.expected(after: " Hello.", of: NSRange(location: 6, length: 9), in: "Notes: um hello")
               == "Notes: Hello.", "the swapped field is predictable")
    }

    private static func testTrust() {
        expect(!SwapTrust.allowsPasteFirst(nil), "an unproven app waits for cleanup, as before")
        expect(SwapTrust.afterProbe(nil, passed: false) == nil, "a failed check proves nothing")
        expect(SwapTrust.afterProbe(nil, passed: true) == 0, "a passed check proves the app")
        expect(SwapTrust.allowsPasteFirst(0), "a proven app pastes first")
        expect(SwapTrust.afterSwap(0, done: false) == 1 && SwapTrust.allowsPasteFirst(1),
               "one missed swap is tolerated")
        expect(SwapTrust.afterSwap(1, done: false) == 2 && SwapTrust.allowsPasteFirst(2),
               "two missed swaps in a row no longer turn pasting first off")
        expect(SwapTrust.allowsPasteFirst(SwapTrust.afterSwap(40, done: false)),
               "no number of missed swaps locks a proven app out")
        expect(SwapTrust.afterSwap(1, done: true) == 0, "a good swap clears the count")
        expect(!SwapTrust.countsAgainstApp(reason: "edited") && !SwapTrust.countsAgainstApp(reason: "focus_moved"),
               "sending or clicking away early is the user's choice and never counts against the app")
        expect(SwapTrust.countsAgainstApp(reason: "not_found") && SwapTrust.countsAgainstApp(reason: "select_unconfirmed"),
               "a swap the app got in the way of still counts")
        expect(SwapTrust.afterProbe(2, passed: true) == 2, "a later check leaves the count alone")
    }

    private static func testUsualOrder() {
        let field = Field(), tidy = field.make()
        field.begin(tidy, "um hello")
        expect(tidy.isActive, "busy from the moment the raw paste is requested")
        field.pendingPaste?()
        field.pendingLocate?(true)
        expect(field.endings.isEmpty, "nothing ends before cleanup answers")
        tidy.cleanupFinished(text: "Hello.", didRefine: true)
        expect(field.swaps.isEmpty, "the swap waits for the field")
        field.pendingSwap?(nil)
        expect(field.pasted == ["um hello"] && field.swaps == ["Hello."], "raw text first, then the cleaned text")
        expect(field.endings == [.swapped("Hello.")], "ends as swapped")
        expect(!tidy.isActive, "idle afterwards")
        expect(!field.events.joined().contains("hello") && !field.events.joined().contains("Hello"),
               "events never carry the words")
    }

    private static func testCleanupBeforeRawPaste() {
        let field = Field(), tidy = field.make()
        field.begin(tidy, "um hello")
        tidy.cleanupFinished(text: "Hello.", didRefine: true)      // e.g. an early draft was reused at once
        expect(field.endings == [.single("Hello.")], "cleanup first means one ordinary paste")
        field.pendingPaste?()
        expect(field.pasted.isEmpty, "the raw paste is dropped, so nothing lands twice")
        expect(field.pendingLocate == nil && field.pendingSwap == nil, "no locate or swap follows")
    }

    private static func testCleanupWhileLocating() {
        let field = Field(), tidy = field.make()
        field.begin(tidy, "um hello")
        field.pendingPaste?()
        tidy.cleanupFinished(text: "Hello.", didRefine: true)
        expect(field.pendingSwap == nil && field.endings.isEmpty, "cleanup waits for the location")
        tidy.cleanupFinished(text: "Something else.", didRefine: true)
        field.pendingLocate?(true)
        field.pendingSwap?(nil)
        expect(field.endings == [.swapped("Hello.")], "only the first cleanup answer counts")
    }

    private static func testNothingToSwap() {
        var field = Field(), tidy = field.make()
        field.begin(tidy, "Hello.")
        field.pendingPaste?(); field.pendingLocate?(true)
        tidy.cleanupFinished(text: "Hello.", didRefine: true)
        expect(field.endings == [.unchanged("Hello.")] && field.pendingSwap == nil,
               "identical cleaned text leaves the field alone")

        field = Field(); tidy = field.make()
        field.begin(tidy, "um hello")
        field.pendingPaste?(); field.pendingLocate?(false)
        tidy.cleanupFinished(text: "um hello", didRefine: false)
        expect(field.endings == [.unchanged("um hello")], "failed cleanup keeps the raw words, as before")
    }

    private static func testKeptWhenNotFoundOrRefused() {
        var field = Field(), tidy = field.make()
        field.begin(tidy, "um hello")
        field.pendingPaste?(); field.pendingLocate?(false)
        tidy.cleanupFinished(text: "Hello.", didRefine: true)
        expect(field.endings == [.kept(final: "Hello.", reason: "not_found")] && field.pendingSwap == nil,
               "text that cannot be located is never swapped")

        field = Field(); tidy = field.make()
        field.pasteResult = " um hello"
        field.begin(tidy, "um hello")
        field.pendingPaste?(); field.pendingLocate?(true)
        tidy.cleanupFinished(text: "Hello.", didRefine: true)
        field.pendingSwap?("edited")
        expect(field.endings == [.kept(final: "Hello.", reason: "edited")] && field.swaps.isEmpty,
               "an edited field keeps the raw words")
    }

    private static func testRawPasteFailure() {
        var field = Field(), tidy = field.make()
        field.pasteResult = .some(nil)
        field.begin(tidy, "um hello")
        field.pendingPaste?()
        expect(field.endings.isEmpty, "a failed raw paste still waits for cleanup")
        tidy.cleanupFinished(text: "Hello.", didRefine: true)
        expect(field.endings == [.single("Hello.")] && field.pendingLocate == nil,
               "then the cleaned text goes in the ordinary way")

        field = Field(); tidy = field.make()
        field.pasteResult = .some(nil)
        field.begin(tidy, "um hello")
        expect(!tidy.cancel(), "nothing was pasted, so cancelling leaves nothing behind")
    }

    private static func testGate() {
        let gate = TidyGate()
        var ran: [String] = []
        gate.afterCurrent { ran.append("free") }
        expect(ran == ["free"], "with nothing pending the next dictation goes straight in")

        gate.enter()
        gate.afterCurrent { ran.append("second") }
        expect(ran == ["free"] && gate.isBusy, "the next dictation waits while the earlier one is being tidied")
        gate.leave()
        expect(ran == ["free", "second"] && !gate.isBusy, "it goes in as soon as the earlier one is done")
        gate.leave()
        expect(ran == ["free", "second"], "and only once")

        gate.enter()
        gate.afterCurrent { ran.append("cancelled") }
        gate.afterCurrent { ran.append("third") }
        gate.leave()
        expect(ran == ["free", "second", "third"], "only the latest waiting dictation is kept")

        gate.enter()
        gate.leave()
        gate.afterCurrent { ran.append("after") }
        expect(ran.last == "after", "a finished wait leaves nothing behind")
    }

    private static func testCancelAndStaleCallbacks() {
        var field = Field(), tidy = field.make()
        field.begin(tidy, "um hello")
        expect(!tidy.cancel(), "cancel before the raw paste: nothing in the field")
        field.pendingPaste?()
        expect(field.pasted.isEmpty, "a cancelled dictation never pastes")

        field = Field(); tidy = field.make()
        field.begin(tidy, "um hello")
        field.pendingPaste?(); field.pendingLocate?(true)
        expect(tidy.cancel(), "cancel while waiting reports the raw words are in the field")
        tidy.cleanupFinished(text: "Hello.", didRefine: true)
        expect(field.endings.isEmpty && field.pendingSwap == nil, "late cleanup after cancel does nothing")

        field = Field(); tidy = field.make()
        field.begin(tidy, "first one")
        field.pendingPaste?(); field.pendingLocate?(true)
        tidy.cleanupFinished(text: "First one.", didRefine: true)
        let staleSwap = field.pendingSwap
        field.pendingSwap = nil
        field.begin(tidy, "second one")                 // a newer dictation takes over
        staleSwap?(nil)
        expect(field.endings.isEmpty, "an older swap can never finish a newer dictation")
        field.pendingPaste?(); field.pendingLocate?(true)
        tidy.cleanupFinished(text: "Second one.", didRefine: true)
        field.pendingSwap?(nil)
        expect(field.endings == [.swapped("Second one.")], "the newer dictation completes on its own")
    }
}
