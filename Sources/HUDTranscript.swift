import Foundation

/// Keep real text separate from status copy. A dictated sentence beginning with
/// "Listening" must not be mistaken for a placeholder and erased during cleanup.
struct HUDTranscript {
    private(set) var text = ""
    private(set) var hasTranscript = false

    mutating func listen(hint: String) {
        hasTranscript = false
        text = hint
    }

    mutating func process() {
        if !hasTranscript { text = "Waiting for the completed transcript…" }
    }

    mutating func receive(_ transcript: String) {
        hasTranscript = !transcript.isEmpty
        text = transcript
    }

    mutating func reset() { hasTranscript = false; text = "" }
}
