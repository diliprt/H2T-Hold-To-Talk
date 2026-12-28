import Foundation

@main
struct HUDTranscriptTests {
    static func main() {
        var preview = HUDTranscript()
        preview.listen(hint: "Listening… release Fn to transcribe")
        precondition(!preview.hasTranscript)
        preview.process()
        precondition(preview.text == "Waiting for the completed transcript…")
        preview.receive("Listening carefully is important.")
        preview.process()
        precondition(preview.text == "Listening carefully is important.")
        precondition(preview.hasTranscript)
        preview.receive("A cleaned sentence.")
        precondition(preview.text == "A cleaned sentence.")
        preview.reset()
        precondition(preview.text.isEmpty && !preview.hasTranscript)
        preview.listen(hint: "New session")
        precondition(preview.text == "New session" && !preview.hasTranscript)
        print("✓ HUD transcript preview tests passed")
    }
}
