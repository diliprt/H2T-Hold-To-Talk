import Foundation
import Darwin

/// Measures the transcript-to-cleanup portion of H2T's real warm Claude Voice
/// session. It types a finalized transcript into the same interactive, tool-free
/// Haiku session and waits for H2T's production hooks to capture the answer.
@main
struct ClaudeSessionLatencyBenchmark {
    private static let transcript = "Um, I think, uh, we should probably send the revised proposal to Alice by Friday, Friday afternoon."

    private enum Variant: String {
        case legacy
        case minimal
        case reset
    }

    static func main() throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let runs = arguments.compactMap(Int.init).first ?? 3
        let variant = arguments.compactMap(Variant.init(rawValue:)).first ?? .reset
        guard let claude = CLIPathResolver.executableURL(for: .claude) else {
            throw BenchmarkError("Claude Code CLI is not installed")
        }
        let h2t = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Applications/H2T.app/Contents/MacOS/H2T")
        guard FileManager.default.isExecutableFile(atPath: h2t.path) else {
            throw BenchmarkError("Installed H2T app was not found")
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("H2TClaudeLatencyBenchmark-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = chmod(directory.path, S_IRWXU)
        defer { try? FileManager.default.removeItem(at: directory) }

        let capture = directory.appendingPathComponent("transcript.json")
        let control = directory.appendingPathComponent("control.json")
        let refinement = directory.appendingPathComponent("refinement.json")
        let contextReset = directory.appendingPathComponent("context-reset")
        let settingsURL = directory.appendingPathComponent("settings.json")
        let settings = ClaudeVoiceSettings.make(
            language: "en",
            appExecutable: h2t,
            captureFile: capture,
            controlFile: control,
            refinementFile: refinement,
            contextResetFile: contextReset)
        try writeJSON(settings, to: settingsURL)
        try writeJSON([
            "provider": RefinementProvider.claude.rawValue,
            "mode": RefinementMode.clean.rawValue,
        ], to: control)

        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        var size = winsize(ws_row: 40, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&masterFD, &slaveFD, nil, nil, &size) == 0 else {
            throw BenchmarkError("Could not open a terminal for Claude Code")
        }
        let master = FileHandle(fileDescriptor: masterFD, closeOnDealloc: true)
        let slave = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)
        let output = TextBuffer()
        let process = Process()
        process.executableURL = claude
        if variant == .legacy {
            process.arguments = [
                "--settings", settingsURL.path,
                "--setting-sources", "",
                "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#,
                "--tools", "", "--permission-mode", "dontAsk", "--no-chrome",
                "--model", "haiku", "--name", "H2T Voice",
            ]
        } else {
            process.arguments = ClaudeVoiceSettings.launchArguments(settingsURL: settingsURL)
        }
        // Match the production trusted workspace; keep all probe hook files
        // unique so the running app and this no-microphone test cannot collide.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("H2TClaudeVoice", isDirectory: true)
        process.standardInput = slave
        process.standardOutput = slave
        process.standardError = slave
        process.environment = subscriptionOnlyEnvironment()
        master.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { output.append(String(decoding: data, as: UTF8.self)) }
        }

        let prewarmStarted = Date()
        try process.run()
        try? slave.close()
        defer {
            master.readabilityHandler = nil
            if process.isRunning { process.terminate() }
            try? master.close()
        }

        var trusted = false
        let ready = wait(until: Date().addingTimeInterval(20)) {
            let plain = ClaudeVoiceSTTClient.stripTerminalControl(output.value)
            if !trusted, ClaudeVoiceSTTClient.isWorkspaceTrustPrompt(plain) {
                trusted = true
                output.clear()
                try? master.write(contentsOf: Data([0x0D]))
                return false
            }
            return ClaudeVoiceSTTClient.isPromptReady(plain)
        }
        guard ready else {
            throw BenchmarkError("Claude Code did not become ready; terminal_bytes=\(output.value.utf8.count)")
        }
        print(String(format: "prewarm_seconds=%.3f ready=true",
                     Date().timeIntervalSince(prewarmStarted)))

        var durations: [TimeInterval] = []
        for run in 1...runs {
            try? FileManager.default.removeItem(at: capture)
            try? FileManager.default.removeItem(at: refinement)
            output.clear()
            let started = Date()
            try master.write(contentsOf: Data(transcript.utf8))
            Thread.sleep(forTimeInterval: 0.2)
            try master.write(contentsOf: Data([0x0D]))

            var transcriptSeconds: TimeInterval?
            let completed = wait(until: Date().addingTimeInterval(30)) {
                if transcriptSeconds == nil, FileManager.default.fileExists(atPath: capture.path) {
                    transcriptSeconds = Date().timeIntervalSince(started)
                }
                return FileManager.default.fileExists(atPath: refinement.path)
            }
            let elapsed = Date().timeIntervalSince(started)
            guard completed,
                  let data = try? Data(contentsOf: refinement),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let refined = object["text"] as? String,
                  !refined.isEmpty
            else {
                throw BenchmarkError(
                    "Claude cleanup run \(run) did not complete; captured=\(transcriptSeconds != nil); terminal_bytes=\(output.value.utf8.count)")
            }

            let cleanupSeconds = elapsed - (transcriptSeconds ?? 0)
            let outcome = CLIRefiner.validatedOutcome(original: transcript, candidate: refined,
                                                     mode: .clean, provider: .claude)
            durations.append(cleanupSeconds)
            print(String(
                format: "run=%d transcript_seconds=%.3f cleanup_seconds=%.3f refined=%@",
                run,
                transcriptSeconds ?? elapsed,
                cleanupSeconds, outcome.didRefine ? "true" : "false"))
            // The only text printed here comes from the fixed synthetic fixture.
            print("synthetic_result=\(outcome.text)")
            if let message = outcome.message { print("validation=\(message)") }

            if variant == .reset {
                output.clear()
                try? FileManager.default.removeItem(at: contextReset)
                try master.write(contentsOf: Data(ClaudeVoiceSettings.contextResetCommand.utf8))
                let reset = wait(until: Date().addingTimeInterval(10)) {
                    FileManager.default.fileExists(atPath: contextReset.path)
                }
                guard reset else {
                    throw BenchmarkError(
                        "Claude context reset did not return to a ready prompt; terminal_bytes=\(output.value.utf8.count)")
                }
            }
            Thread.sleep(forTimeInterval: 0.15)
        }

        let mean = durations.reduce(0, +) / Double(durations.count)
        let sorted = durations.sorted()
        let median = sorted[sorted.count / 2]
        print(String(format: "summary provider=claude-warm variant=%@ runs=%d mean=%.3f median=%.3f",
                     variant.rawValue, runs, mean, median))
    }

    private static func writeJSON(_ object: Any, to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted])
        try data.write(to: url, options: .atomic)
        _ = chmod(url.path, S_IRUSR | S_IWUSR)
    }

    private static func wait(until deadline: Date, condition: () -> Bool) -> Bool {
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
    }

    private static func subscriptionOnlyEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        [
            "OPENAI_API_KEY", "OPENAI_BASE_URL", "OPENAI_API_BASE",
            "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL",
            "XAI_API_KEY", "XAI_BASE_URL",
        ].forEach { environment.removeValue(forKey: $0) }
        environment["TERM"] = "xterm-256color"
        environment["NO_COLOR"] = "1"
        environment["COLUMNS"] = "120"
        environment["LINES"] = "40"
        return environment
    }
}

private final class TextBuffer {
    private let lock = NSLock()
    private var text = ""

    var value: String {
        lock.lock(); defer { lock.unlock() }
        return text
    }

    func append(_ value: String) {
        lock.lock()
        text.append(value)
        if text.count > 100_000 { text = String(text.suffix(60_000)) }
        lock.unlock()
    }

    func clear() {
        lock.lock(); text = ""; lock.unlock()
    }
}

private struct BenchmarkError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
