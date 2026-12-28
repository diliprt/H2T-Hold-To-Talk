import Foundation

@main
struct LatencyBenchmark {
    static func main() {
        let providerName = CommandLine.arguments.dropFirst().first ?? "codex"
        guard let provider = RefinementProvider(rawValue: providerName) else {
            FileHandle.standardError.write(Data("usage: latency-benchmark [codex|claude|grok] [runs]\n".utf8))
            exit(2)
        }
        let runs = CommandLine.arguments.dropFirst(2).first.flatMap(Int.init) ?? 3
        CLIRefiner.timeoutOverride = CommandLine.arguments.dropFirst(3).first.flatMap(Double.init)
        CLIRefiner.onTimingEvent = { print($0) }
        let transcript = "Um, I think, uh, we should probably send the revised proposal to Alice by Friday, Friday afternoon."

        if provider == .codex {
            let warmStarted = Date()
            var ready: Bool?
            CLIRefiner.prepare(.codex) { ready = $0 }
            let warmDeadline = Date().addingTimeInterval(15)
            while ready == nil, Date() < warmDeadline {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
            }
            print(String(format: "prewarm_seconds=%.3f ready=%@",
                         Date().timeIntervalSince(warmStarted), ready == true ? "true" : "false"))
        }

        var durations: [TimeInterval] = []
        for run in 1...runs {
            let started = Date()
            var result: RefinementOutcome?
            _ = CLIRefiner.refine(transcript, mode: .clean, provider: provider) {
                result = $0
            }

            let deadline = Date().addingTimeInterval(60)
            while result == nil, Date() < deadline {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
            }

            let elapsed = Date().timeIntervalSince(started)
            durations.append(elapsed)
            let outcome = result
            print(String(format: "run=%d seconds=%.3f refined=%@", run, elapsed,
                         outcome?.didRefine == true ? "true" : "false"))
            if let message = outcome?.message { print("message=\(message)") }
            if let outcome { print("synthetic_result=\(outcome.text)") }
        }

        let mean = durations.reduce(0, +) / Double(durations.count)
        let sorted = durations.sorted()
        let median = sorted[sorted.count / 2]
        print(String(format: "summary provider=%@ runs=%d mean=%.3f median=%.3f",
                     provider.rawValue, runs, mean, median))
        CLIRefiner.shutdown()
    }
}
