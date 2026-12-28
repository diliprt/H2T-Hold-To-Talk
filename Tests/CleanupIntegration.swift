import Foundation
import Darwin

/// Explicit opt-in cloud test. No microphone, insertion, user dictations or
/// API keys. Runs the actual PTY state machine and production hooks, or the
/// actual Codex app-server, against fixed synthetic text.
@main
struct CleanupIntegration {
    struct Fixture {
        let mode: RefinementMode
        let text: String
        let required: [String]
        let forbidden: [String]
    }

    static func main() throws {
        setbuf(stdout, nil)
        if let destination = ClaudeVoiceHook.destination(from: CommandLine.arguments) {
            exit(ClaudeVoiceHook.run(destination: destination,
                                    control: ClaudeVoiceHook.control(from: CommandLine.arguments)))
        }
        if let destination = ClaudeCleanupHook.destination(from: CommandLine.arguments) {
            exit(ClaudeCleanupHook.run(destination: destination))
        }
        if let destination = ClaudeContextResetHook.destination(from: CommandLine.arguments) {
            exit(ClaudeContextResetHook.run(destination: destination))
        }
        let provider = CommandLine.arguments.dropFirst().first.flatMap(RefinementProvider.init(rawValue:)) ?? .claude
        let legacy = CommandLine.arguments.contains("--legacy-deadline")
        guard provider != .grok else { fatalError("Live test supports installed Claude/Codex only") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("H2TCleanupIntegration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        VocabularyStore.shared = VocabularyStore(url: directory.appendingPathComponent("dictionary.json"))

        let basic = Fixture(mode: .clean,
            text: "Um, I think, uh, we should probably send the revised proposal to Alice by Friday, Friday afternoon.",
            required: ["Alice", "Friday", "proposal"], forbidden: ["um", "uh", "Friday, Friday"])
        let fixtures = legacy ? [basic] : [basic, basic, basic,
            Fixture(mode: .polish, text: "Um, we need to, we need to review the proposal and send it to Alice by Friday.",
                    required: ["proposal", "Alice", "Friday"], forbidden: ["um", "we need to, we need to"]),
            Fixture(mode: .concise, text: "Uh, please email jane@example.com and run --dry-run on /tmp/demo for 42 files.",
                    required: ["jane@example.com", "--dry-run", "/tmp/demo", "42"], forbidden: ["uh"]),
            Fixture(mode: .clean, text: "Um, umm, uh, uhh, hmm, hello world.",
                    required: ["hello", "world"], forbidden: ["um", "umm", "uh", "uhh", "hmm"]),
            Fixture(mode: .clean, text: "Um, the app says not logged in and usage limit, but I am logged in.",
                    required: ["not logged in", "usage limit"], forbidden: ["um"]),
            Fixture(mode: .professional, text: "Um, please review the proposal and send your feedback to Alice by Friday.",
                    required: ["proposal", "Alice", "Friday"], forbidden: ["um"]),
            Fixture(mode: .developerPrompt, text: "Uh, add a Python function that adds two numbers. Do not use any external packages.",
                    required: ["Python", "two numbers", "external packages"], forbidden: ["uh"]),
            Fixture(mode: .clean, text: "Keep the word um in the example sentence.",
                    required: ["word um", "example"], forbidden: []),
            Fixture(mode: .raw, text: "Um, leave this exactly, uh, as spoken.", required: [], forbidden: [])]

        let client = ClaudeVoiceSTTClient(cleanupTimeoutOverride: legacy ? 3.28 : nil)
        client.onTimingEvent = { print($0) }
        defer { client.shutdown(); CLIRefiner.shutdown() }
        CLIRefiner.timeoutOverride = legacy ? 3.28 : nil
        CLIRefiner.onTimingEvent = { print($0) }
        var failures = 0
        for (index, fixture) in fixtures.enumerated() {
            var outcome: RefinementOutcome?
            var captureAt: Date?
            var failure: String?
            let started = Date()
            if provider == .claude && !CommandLine.arguments.contains("--external") {
                client.diagnosticTranscript = fixture.text
                client.onReady = { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { client.finish() } }
                client.onTranscriptFinalized = { _, _ in captureAt = Date() }
                client.onFailure = { failure = $0 }
                client.onComplete = { result in
                    if let candidate = result.refinedText {
                        outcome = CLIRefiner.validatedOutcome(original: result.transcript, candidate: candidate,
                                                             mode: fixture.mode, provider: .claude)
                    } else {
                        outcome = RefinementOutcome(text: result.transcript, didRefine: false,
                                                    message: result.refinementMessage)
                    }
                }
                client.start(language: "en", refinementMode: fixture.mode, refinementProvider: provider)
            } else {
                captureAt = Date()
                CLIRefiner.refine(fixture.text, mode: fixture.mode, provider: provider) { outcome = $0 }
            }
            let deadline = Date().addingTimeInterval(90)
            while outcome == nil, failure == nil, Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            let text = outcome?.text ?? ""
            let words = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            let contentOK = fixture.required.allSatisfy { text.localizedCaseInsensitiveContains($0) }
                && fixture.forbidden.allSatisfy { $0.contains(" ") ? !text.localizedCaseInsensitiveContains($0) : !words.contains($0.lowercased()) }
            let passed = fixture.mode == .raw
                ? text == fixture.text && outcome?.didRefine == false && outcome?.message == nil
                : outcome?.didRefine == true && contentOK
            if !passed { failures += 1 }
            print(String(format: "integration provider=%@ run=%d mode=%@ cleanup_seconds=%.3f passed=%@",
                         provider.rawValue, index + 1, fixture.mode.rawValue,
                         Date().timeIntervalSince(captureAt ?? started), passed ? "true" : "false"))
            print("synthetic_result=\(text)")
            if let message = outcome?.message ?? failure { print("reason=\(message)") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        print("integration_summary provider=\(provider.rawValue) runs=\(fixtures.count) failures=\(failures)")
        if failures > 0 {
            client.shutdown()
            CLIRefiner.shutdown()
            try? FileManager.default.removeItem(at: directory)
            exit(1)
        }
    }
}
