import Cocoa
import ApplicationServices

enum Log { static func write(_ message: String) {} }

@main
struct VocabularyWatcherTests {
    static func main() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("H2TWatcherTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        VocabularyStore.shared = VocabularyStore(url: temporary.appendingPathComponent("vocabulary.json"))
        try VocabularyStore.shared.update { $0.learnFromEdits = true }
        // A token only: these tests never read the user's focused field or microphone.
        let target = AXUIElementCreateApplication(getpid())
        var reads = 0
        let watcher = PostInsertEditWatcher(readValue: { _ in
            reads += 1
            return reads == 1 ? "Header Use Qwill please Footer" : "Header Use Quill please Footer"
        }, interval: 0.002)
        watcher.start(inserted: "Use Qwill please", target: target)
        spin(0.08)
        let entries = try VocabularyStore.shared.snapshot().entries
        precondition(entries.contains { $0.term == "Quill" && $0.aliases == ["Qwill"] && $0.approved })
        precondition(VocabularyStore.shared.promptBlock(for: "Use Qwill please").contains("Quill"), "Captured edits must guide the next cleanup without approval")
        let finishedReads = reads
        spin(0.02)
        precondition(reads == finishedReads, "Watcher must stop after saving")

        var focusReads = 0
        let focusWatcher = PostInsertEditWatcher(readValue: { _ in
            focusReads += 1
            return focusReads == 1 ? "Use Clawed" : nil // Focus/consent no longer valid.
        }, interval: 0.002)
        focusWatcher.start(inserted: "Use Clawed", target: target)
        spin(0.05)
        precondition(focusReads == 2, "No continued reads after focus loss")

        var cancelledReads = 0
        let cancelled = PostInsertEditWatcher(readValue: { _ in cancelledReads += 1; return "Qwill" }, interval: 0.002)
        cancelled.start(inserted: "Qwill", target: target)
        cancelled.cancel()
        spin(0.03)
        precondition(cancelledReads == 0, "Cancelled watcher must never read")

        var unreadableReads = 0
        let ambiguous = PostInsertEditWatcher(readValue: { _ in
            unreadableReads += 1
            return "Qwill Qwill"
        }, interval: 0.002)
        ambiguous.start(inserted: "Qwill", target: target)
        spin(0.05)
        precondition(unreadableReads == 4, "Ambiguous insertion retries must be bounded")
        print("✓ edit watcher lifecycle tests passed (simulated fields)")
    }

    private static func spin(_ duration: TimeInterval) {
        let deadline = Date().addingTimeInterval(duration)
        while Date() < deadline { _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001)) }
    }
}
