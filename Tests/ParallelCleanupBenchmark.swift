import Foundation
import Darwin

/// Real cloud cleanup over scripted transcript events. No microphone/paste.
/// The draft never receives a word earlier than the scripted preview event.
@main struct ParallelCleanupBenchmark {
    struct Scenario {
        let name: String
        let events: [(TimeInterval, String)]
        let released: TimeInterval
        let final: String
    }
    static func main() {
        setbuf(stdout, nil)
        let provider = CommandLine.arguments.dropFirst().first.flatMap(RefinementProvider.init(rawValue:)) ?? .claude
        let text = "Um, please send the revised proposal to Alice by Friday afternoon."
        let correction = "Um, please send the revised proposal to Alice by Thursday afternoon."
        let scenarios = [
            Scenario(name: "short_gap", events: [(0, "Um, please send the revised proposal"), (1.3, text)], released: 2.1, final: text),
            Scenario(name: "pause_before_release", events: [(0, "Um, please send the revised proposal"), (1.3, text)], released: 3.5, final: text),
            Scenario(name: "final_correction", events: [(0, text)], released: 0.65, final: correction),
            Scenario(name: "no_preview", events: [], released: 0.5, final: text),
        ]
        CLIRefiner.prepare(provider)
        CLIRefiner.prepare(provider, lane: .preview)
        defer { CLIRefiner.shutdown() }
        var failed = false
        for (index, scenario) in scenarios.enumerated() {
            // Alternate order to avoid consistently giving one path a cache advantage.
            let paths = index.isMultiple(of: 2) ? [false, true] : [true, false]
            for parallel in paths {
                let pipeline = ParallelCleanup()
                pipeline.onEvent = { print("scenario=\(scenario.name) \($0)") }
                pipeline.begin(mode: .polish, provider: provider)
                let start = Date()
                var result: RefinementOutcome?
                var completedAt: Date?
                var task: RefinementTask?
                let deliver: (RefinementOutcome) -> Void = { result = $0; completedAt = Date() }
                if parallel {
                    for (at, snapshot) in scenario.events {
                        DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                            var screen = ClaudeLivePreview()
                            screen.feed("\u{1b}[2J\u{1b}[H──────────── H2T Voice ─\r\n❯ \(snapshot)\r\n────────────\r\n● REC · tap to send")
                            if let preview = screen.transcript { pipeline.update(preview) }
                        }
                    }
                }
                // 250ms models final transcription arrival, measured separately
                // from the release. Both paths receive final text at this point.
                DispatchQueue.main.asyncAfter(deadline: .now() + scenario.released + 0.25) {
                    if parallel { pipeline.finish(scenario.final, completion: deliver) }
                    else { task = CLIRefiner.refine(scenario.final, mode: .polish, provider: provider, completion: deliver) }
                }
                while result == nil && Date().timeIntervalSince(start) < 65 {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                }
                let valid = result?.didRefine == true && result?.text.contains("Alice") == true
                    && result?.text.contains(scenario.name == "final_correction" ? "Thursday" : "Friday") == true
                    && !(scenario.name == "final_correction" && result?.text.contains("Friday") == true)
                failed = failed || !valid
                let seconds = (completedAt ?? Date()).timeIntervalSince(start) - scenario.released
                print(String(format: "benchmark scenario=%@ parallel=%@ release_to_result=%.3fs valid=%@",
                             scenario.name, parallel ? "true" : "false", seconds, valid ? "true" : "false"))
                print("synthetic_result=\(result?.text ?? "<none>")")
                task?.cancel(); pipeline.cancel()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            }
        }
        CLIRefiner.shutdown()
        print("parallel_benchmark_failed=\(failed)")
        if failed { exit(1) }
    }
}
