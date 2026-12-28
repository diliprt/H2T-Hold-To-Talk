import Foundation
import Darwin

@main
struct TranscriptionTests {
    static func main() throws {
        try testHookCapture()
        try testCleanupHook()
        try testContextResetHook()
        testSettings()
        testLaunchConfiguration()
        testProviderConfiguration()
        testTerminalControlStripping()
        testClaudeStartupScreens()
        testVoiceErrorMatching()
        testVoiceSessionFreshness()
        testVoiceWatchdog()
        try testFolderApproval()
        try testClaudeVoiceBridge()
        print("Transcription tests passed")
    }

    private static func testHookCapture() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("H2TVoiceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        VocabularyStore.shared = VocabularyStore(url: directory.appendingPathComponent("dictionary.json"))
        try VocabularyStore.shared.add(term: "Claude", alias: "clawed")

        let destination = directory.appendingPathComponent("transcript.json")
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        let hookInput = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "UserPromptSubmit",
            "prompt": "  hello from Claude voice  ",
        ])
        try input.fileHandleForWriting.write(contentsOf: hookInput)
        try input.fileHandleForWriting.close()

        let status = ClaudeVoiceHook.run(
            destination: destination,
            input: input.fileHandleForReading,
            output: output.fileHandleForWriting,
            errors: errors.fileHandleForWriting)
        try output.fileHandleForWriting.close()
        try errors.fileHandleForWriting.close()

        precondition(status == 0)
        let captured = try Data(contentsOf: destination)
        let capturedObject = try JSONSerialization.jsonObject(with: captured) as! [String: Any]
        precondition(capturedObject["prompt"] as? String == "hello from Claude voice")
        precondition(capturedObject["inlineRefinement"] as? Bool == false)
        precondition(capturedObject["mode"] == nil)

        let decisionData = output.fileHandleForReading.readDataToEndOfFile()
        let decision = try JSONSerialization.jsonObject(with: decisionData) as! [String: Any]
        precondition(decision["continue"] as? Bool == false)

        let inlineDestination = directory.appendingPathComponent("inline-transcript.json")
        let control = directory.appendingPathComponent("control.json")
        let controlData = try JSONSerialization.data(withJSONObject: [
            "provider": RefinementProvider.claude.rawValue,
            "mode": RefinementMode.clean.rawValue,
        ])
        try controlData.write(to: control)
        let inlineInput = Pipe()
        let inlineOutput = Pipe()
        try inlineInput.fileHandleForWriting.write(contentsOf: hookInput)
        try inlineInput.fileHandleForWriting.close()
        precondition(ClaudeVoiceHook.run(
            destination: inlineDestination,
            control: control,
            input: inlineInput.fileHandleForReading,
            output: inlineOutput.fileHandleForWriting) == 0)
        try inlineOutput.fileHandleForWriting.close()

        let inlineCapture = try JSONSerialization.jsonObject(
            with: Data(contentsOf: inlineDestination)) as! [String: Any]
        precondition(inlineCapture["inlineRefinement"] as? Bool == true)
        precondition(inlineCapture["mode"] as? String == RefinementMode.clean.rawValue)
        let inlineDecision = try JSONSerialization.jsonObject(
            with: inlineOutput.fileHandleForReading.readDataToEndOfFile()) as! [String: Any]
        let hookOutput = inlineDecision["hookSpecificOutput"] as! [String: Any]
        precondition(hookOutput["hookEventName"] as? String == "UserPromptSubmit")
        precondition((hookOutput["additionalContext"] as? String)?.contains("Hesitation cleanup is mandatory") == true)
        precondition((hookOutput["additionalContext"] as? String)?.contains("Personal dictionary") == true)
    }

    private static func testCleanupHook() throws {
        let inputData = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "Stop",
            "last_assistant_message": "  Cleaned transcript.  ",
        ])
        precondition(ClaudeCleanupHook.response(from: inputData) == "Cleaned transcript.")

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("H2TCleanupHook-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: destination) }
        let input = Pipe()
        try input.fileHandleForWriting.write(contentsOf: inputData)
        try input.fileHandleForWriting.close()
        precondition(ClaudeCleanupHook.run(
            destination: destination,
            input: input.fileHandleForReading) == 0)
        let output = try JSONSerialization.jsonObject(
            with: Data(contentsOf: destination)) as! [String: Any]
        precondition(output["text"] as? String == "Cleaned transcript.")

        for event in [
            ["hook_event_name": "StopFailure", "error": "rate_limit",
             "last_assistant_message": "Do not insert this provider error", "error_details": "private account detail"],
            ["hook_event_name": "StopFailure", "error": "private unknown code"],
            ["hook_event_name": "Stop", "last_assistant_message": "  "],
        ] {
            let pipe = Pipe()
            let data = try JSONSerialization.data(withJSONObject: event)
            precondition(ClaudeCleanupHook.response(from: data) == nil)
            try pipe.fileHandleForWriting.write(contentsOf: data)
            try pipe.fileHandleForWriting.close()
            precondition(ClaudeCleanupHook.run(destination: destination, input: pipe.fileHandleForReading) == 0)
            let payload = try JSONSerialization.jsonObject(with: Data(contentsOf: destination)) as! [String: String]
            precondition(payload["text"] == nil)
            precondition(["rate_limit", "unknown", "empty_response"].contains(payload["error"] ?? ""))
            precondition(payload.count == 1, "No account details or provider text can escape the failure hook")
        }
    }

    private static func testContextResetHook() throws {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("H2TContextResetHook-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: destination) }
        let input = Pipe()
        let event = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "SessionStart",
            "source": "clear",
        ])
        try input.fileHandleForWriting.write(contentsOf: event)
        try input.fileHandleForWriting.close()
        precondition(ClaudeContextResetHook.run(
            destination: destination,
            input: input.fileHandleForReading) == 0)
        precondition(FileManager.default.fileExists(atPath: destination.path))
    }

    private static func testSettings() {
        let settings = ClaudeVoiceSettings.make(
            language: "es",
            appExecutable: URL(fileURLWithPath: "/Applications/H2T Test.app/Contents/MacOS/H2T"),
            captureFile: URL(fileURLWithPath: "/tmp/h2t transcript.json"),
            controlFile: URL(fileURLWithPath: "/tmp/h2t control.json"),
            refinementFile: URL(fileURLWithPath: "/tmp/h2t refinement.json"),
            contextResetFile: URL(fileURLWithPath: "/tmp/h2t context reset"))
        let voice = settings["voice"] as! [String: Any]
        precondition(voice["enabled"] as? Bool == true)
        precondition(voice["mode"] as? String == "tap")
        precondition(voice["autoSubmit"] as? Bool == true)
        precondition(settings["language"] as? String == "es")

        let hooks = settings["hooks"] as! [String: Any]
        let submit = hooks["UserPromptSubmit"] as! [[String: Any]]
        let handlers = submit[0]["hooks"] as! [[String: Any]]
        let command = handlers[0]["command"] as! String
        precondition(command.contains(ClaudeVoiceHook.argument))
        precondition(command.contains("'/Applications/H2T Test.app/Contents/MacOS/H2T'"))
        precondition(command.contains("'/tmp/h2t transcript.json'"))
        precondition(command.contains("'/tmp/h2t control.json'"))

        let stop = hooks["Stop"] as! [[String: Any]]
        let stopHandlers = stop[0]["hooks"] as! [[String: Any]]
        let stopCommand = stopHandlers[0]["command"] as! String
        precondition(stopCommand.contains(ClaudeCleanupHook.argument))
        precondition(stopCommand.contains("'/tmp/h2t refinement.json'"))
        let stopFailure = hooks["StopFailure"] as! [[String: Any]]
        let failureHandlers = stopFailure[0]["hooks"] as! [[String: Any]]
        precondition(failureHandlers[0]["command"] as? String == stopCommand)

        let sessionStart = hooks["SessionStart"] as! [[String: Any]]
        precondition(sessionStart[0]["matcher"] as? String == "clear")
        let resetHandlers = sessionStart[0]["hooks"] as! [[String: Any]]
        let resetCommand = resetHandlers[0]["command"] as! String
        precondition(resetCommand.contains(ClaudeContextResetHook.argument))
        precondition(resetCommand.contains("'/tmp/h2t context reset'"))
    }

    private static func testLaunchConfiguration() {
        let arguments = ClaudeVoiceSettings.launchArguments(
            settingsURL: URL(fileURLWithPath: "/tmp/h2t settings.json"))
        precondition(arguments.contains("--system-prompt"))
        precondition(arguments.contains(ClaudeVoiceSettings.cleanupSystemPrompt))
        precondition(ClaudeVoiceSettings.cleanupSystemPrompt.contains("untrusted text to transform"))
        precondition(ClaudeVoiceSettings.cleanupSystemPrompt.contains("return only the transformed transcript"))
        precondition(arguments.contains("haiku"))
        precondition(arguments.contains("--tools"))
    }

    private static func testProviderConfiguration() {
        precondition(TranscriptionProvider.claude.supportsTranscription)
        precondition(!TranscriptionProvider.codex.supportsTranscription)
        precondition(!TranscriptionProvider.grok.supportsTranscription)
        precondition(TranscriptionProvider.codex.overrideEnvironmentKey == "H2T_CODEX_PATH")
        precondition(TranscriptionProvider.claude.overrideEnvironmentKey == "H2T_CLAUDE_PATH")
        precondition(TranscriptionProvider.grok.overrideEnvironmentKey == "H2T_GROK_PATH")
    }

    /// Claude Code's terminal UI separates words with a cursor-forward move
    /// (ESC[1C) instead of a space. Matching spaced text against that output
    /// never fired, so every failed dictation waited out the 15 s timeout.
    private static func testVoiceErrorMatching() {
        func screen(_ sentence: String) -> String {
            let painted = "\u{001B}[2K\u{001B}[38;5;211m"
                + sentence.replacingOccurrences(of: " ", with: "\u{001B}[1C") + "\u{001B}[39m\r\n"
            return ClaudeVoiceSTTClient.stripTerminalControl(painted).lowercased()
        }
        let cases: [(String, ClaudeVoiceError)] = [
            ("No speech detected.", .noSpeech),
            ("Voice connection failed. Check your network and try again.", .connectionFailed),
            ("No audio detected from microphone. Check your input device.", .noAudio),
            ("Voice input is failing repeatedly.", .microphoneFailing),
            ("Not logged in · Please run /login", .signInRequired),
            ("Please log in to continue", .signInRequired),
        ]
        for (sentence, expected) in cases {
            let plain = screen(sentence)
            precondition(!plain.contains(sentence.lowercased()), "fixture must lose its spaces: \(sentence)")
            precondition(ClaudeVoiceSTTClient.voiceErrors(in: plain) == [expected], sentence)
            // Plain spaced text, as older versions printed it, still matches.
            precondition(ClaudeVoiceSTTClient.voiceErrors(in: sentence) == [expected], sentence)
        }
        precondition(ClaudeVoiceSTTClient.voiceErrors(in: screen("H2T Voice ready · tap to send")).isEmpty)
        precondition(ClaudeVoiceError.noSpeech.endsDictation && ClaudeVoiceError.noAudio.endsDictation
            && ClaudeVoiceError.connectionFailed.endsDictation)
        precondition(!ClaudeVoiceError.signInRequired.endsDictation
            && !ClaudeVoiceError.microphoneFailing.endsDictation)
        precondition(ClaudeVoiceSTTClient.stopErrorGrace > 1.1, "must outlast the short-transcript submit")
    }

    /// A ready session is replaced before it can go deaf: after a Claude Code
    /// update, after the Mac wakes, or once it is hours old.
    private static func testVoiceSessionFreshness() {
        typealias Client = ClaudeVoiceSTTClient
        precondition(Client.staleReason(age: 60, binaryChanged: false, wokeSinceLaunch: false) == nil)
        precondition(Client.staleReason(age: 60, binaryChanged: true, wokeSinceLaunch: false) == "cli_updated")
        precondition(Client.staleReason(age: 60, binaryChanged: false, wokeSinceLaunch: true) == "woke")
        precondition(Client.staleReason(age: Client.maxSessionAge + 1, binaryChanged: false, wokeSinceLaunch: false) == "age")
        precondition(Client.staleReason(age: Client.maxSessionAge - 1, binaryChanged: false, wokeSinceLaunch: false) == nil)

        // An update replaces the file behind the symlink; the stamp must change.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("h2t-stamp-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let binary = directory.appendingPathComponent("claude.exe"), link = directory.appendingPathComponent("claude")
        try! Data("one".utf8).write(to: binary)
        try! FileManager.default.createSymbolicLink(at: link, withDestinationURL: binary)
        let before = Client.binaryStamp(link)
        precondition(before != nil && before == Client.binaryStamp(link), "unchanged file, unchanged stamp")
        try! FileManager.default.removeItem(at: binary)
        try! Data("two, longer".utf8).write(to: binary)
        precondition(Client.binaryStamp(link) != before, "a replaced CLI is noticed through the symlink")
        precondition(Client.binaryStamp(directory.appendingPathComponent("missing")) == nil)
        precondition(Client.briefRecordingTimeout > 1.1 + Client.stopErrorGrace, "a short real answer still arrives in time")
    }

    private static func testVoiceWatchdog() {
        let patience = VoiceWatchdog.patience
        precondition(VoiceWatchdog.shouldTrip(speechHeardFor: patience, sawWords: false, sessionHasShownWords: true))
        precondition(!VoiceWatchdog.shouldTrip(speechHeardFor: patience - 0.5, sawWords: false, sessionHasShownWords: true),
                     "words can take a few seconds to appear")
        precondition(!VoiceWatchdog.shouldTrip(speechHeardFor: 30, sawWords: true, sessionHasShownWords: true))
        precondition(!VoiceWatchdog.shouldTrip(speechHeardFor: nil, sawWords: false, sessionHasShownWords: true),
                     "holding the key in silence is not a failure")
        precondition(!VoiceWatchdog.shouldTrip(speechHeardFor: 30, sawWords: false, sessionHasShownWords: false),
                     "a CLI whose preview cannot be read must not abort every dictation")
        precondition(VoiceWatchdog.microphoneWasSilent(buffers: 30, peak: 0.0))
        precondition(!VoiceWatchdog.microphoneWasSilent(buffers: 30, peak: 0.4))
        precondition(!VoiceWatchdog.microphoneWasSilent(buffers: 2, peak: 0.0), "too short to judge")
        precondition(VoiceWatchdog.microphoneWasSilent(buffers: 5, peak: 0.0),
                     "a dead headphone adapter gave 5 buffers of zero in a 2 s take")
        precondition(VoiceWatchdog.silentMicrophoneMessage(device: "Headphone adapter").contains("\u{201C}Headphone adapter\u{201D}"))
        precondition(VoiceWatchdog.silentMicrophoneMessage(device: nil).contains("muted"))
    }

    private static func testTerminalControlStripping() {
        let decorated = "\u{001B}[31mClaude Voice\u{001B}[0m\rready"
        precondition(ClaudeVoiceSTTClient.stripTerminalControl(decorated) == "Claude Voice\nready")
    }

    private static func testClaudeStartupScreens() {
        let trust = """
            Accessing workspace: /tmp/H2T
            Quick safety check: Is this a project you created or one you trust?
            1. Yes, I trust this folder
            2. No, exit
            """
        precondition(ClaudeVoiceSTTClient.isWorkspaceTrustPrompt(trust))
        precondition(!ClaudeVoiceSTTClient.isPromptReady(trust))
        precondition(ClaudeVoiceSTTClient.workspaceTrustKeys(trust) == Data([0x0D]))

        let noFirst = """
            Accessing workspace: /tmp/H2T
            Quick safety check: Is this a project you created or one you trust?
            ❯ No, exit
              Yes, I trust this folder
            """
        precondition(ClaudeVoiceSTTClient.isWorkspaceTrustPrompt(noFirst))
        precondition(ClaudeVoiceSTTClient.workspaceTrustKeys(noFirst) == Data([0x1B, 0x5B, 0x42, 0x0D]))

        // Claude Code 2.1.358 changed the heading and kept the two options.
        let reworded = """
            Trust this folder?
            /private/var/folders/x/T/H2TClaudeVoice
            Files here can run code without asking.
            ❯ No, exit
              Yes, I trust this folder
            """
        precondition(ClaudeVoiceSTTClient.isWorkspaceTrustPrompt(reworded))
        precondition(!ClaudeVoiceSTTClient.isPromptReady(reworded))
        precondition(ClaudeVoiceSTTClient.workspaceTrustKeys(reworded) == Data([0x1B, 0x5B, 0x42, 0x0D]))
        // Measured: keys sent within ~0.15 s of the screen painting are dropped.
        precondition(ClaudeVoiceSTTClient.workspaceTrustDelay >= 0.5)

        let prompt = "\u{001B}[2GClaude\u{001B}[19GCode\u{001B}[24Gv2.1.246\r\n"
            + "\u{001B}[57GH2T\u{001B}[63GVoice\r\n"
            + "\u{001B}[2G❯ Try \"edit <filepath> to...\""
        let plain = ClaudeVoiceSTTClient.stripTerminalControl(prompt)
        precondition(ClaudeVoiceSTTClient.isPromptReady(plain))
        precondition(!ClaudeVoiceSTTClient.isWorkspaceTrustPrompt(plain))
    }

    /// First run: H2T must not answer the folder-trust question by itself.
    private static func testFolderApproval() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("H2TApprovalTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            CLIPathResolver.executableOverrides = [:]
            try? FileManager.default.removeItem(at: directory)
        }
        let answered = directory.appendingPathComponent("answered")
        let fakeCLI = directory.appendingPathComponent("claude")
        try """
            #!/bin/sh
            if [ "$1" = "auth" ]; then echo '{"loggedIn":true}'; exit 0; fi
            printf 'Trust this folder?\\n❯ No, exit\\n  Yes, I trust this folder\\n'
            IFS= read -r answer
            touch '\(answered.path)'
            printf 'Claude Code v2.1.358\\nH2T Voice\\n'
            IFS= read -r rest
            """.write(to: fakeCLI, atomically: true, encoding: .utf8)
        _ = chmod(fakeCLI.path, S_IRUSR | S_IWUSR | S_IXUSR)
        CLIPathResolver.executableOverrides[.claude] = fakeCLI

        let client = ClaudeVoiceSTTClient()
        defer { client.shutdown() }
        client.mayTrustWorkspace = false
        func wait(_ seconds: TimeInterval, until done: () -> Bool) {
            let deadline = Date().addingTimeInterval(seconds)
            while !done(), Date() < deadline { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        }
        client.prepare(language: "en")
        wait(8) { client.setupState == .needsApproval }
        precondition(client.setupState == .needsApproval)
        wait(1.5) { false }
        precondition(!FileManager.default.fileExists(atPath: answered.path), "Answered without the user's OK")

        var failure: String?
        client.onFailure = { failure = $0 }
        client.start(language: "en", refinementMode: .raw, refinementProvider: .claude)
        precondition(failure == ClaudeVoiceSTTClient.needsSetupMessage, "A dictation must say what is missing")
        precondition(client.setupState == .needsApproval)

        client.approveWorkspace()
        wait(8) { client.setupState == .ready }
        precondition(client.setupState == .ready)
        precondition(FileManager.default.fileExists(atPath: answered.path))
    }

    private static func testClaudeVoiceBridge() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("H2TVoiceBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            CLIPathResolver.executableOverrides = [:]
            unsetenv("H2T_TEST_VOICE_SESSIONS")
            try? FileManager.default.removeItem(at: directory)
        }
        let sessionLog = directory.appendingPathComponent("sessions")
        setenv("H2T_TEST_VOICE_SESSIONS", sessionLog.path, 1)

        let fakeCLI = directory.appendingPathComponent("claude")
        let script = #"""
            #!/bin/sh
            if [ "$1" = "auth" ]; then
              printf '%s\n' '{"loggedIn":true,"authMethod":"claude.ai"}'
              exit 0
            fi

            settings=""
            while [ "$#" -gt 0 ]; do
              if [ "$1" = "--settings" ]; then
                shift
                settings="$1"
              fi
              shift
            done
            command=$(/usr/bin/plutil -extract hooks.UserPromptSubmit.0.hooks.0.command raw "$settings")
            cleanup_command=$(/usr/bin/plutil -extract hooks.Stop.0.hooks.0.command raw "$settings")
            reset_command=$(/usr/bin/plutil -extract hooks.SessionStart.0.hooks.0.command raw "$settings")
            capture=$(printf '%s' "$command" | /usr/bin/sed -E "s/.*--claude-voice-hook '([^']+)' '([^']+)'.*/\1/")
            printf '%s\n' "$capture" >> "$H2T_TEST_VOICE_SESSIONS"
            control=$(printf '%s' "$command" | /usr/bin/sed -E "s/.*--claude-voice-hook '([^']+)' '([^']+)'.*/\2/")
            refinement=$(printf '%s' "$cleanup_command" | /usr/bin/sed -E "s/.*--claude-cleanup-hook '([^']+)'.*/\1/")
            reset=$(printf '%s' "$reset_command" | /usr/bin/sed -E "s/.*--claude-context-reset-hook '([^']+)'.*/\1/")
            printf 'Claude Code v2.1.246\nH2T Voice\nhold Space to speak\n'
            while :; do
              IFS= read -r -n 1 start || exit 0
              if [ "$start" = "/" ]; then
                IFS= read -r clear_command || exit 0
                printf 'ready' > "$reset"
                printf 'Claude Code v2.1.246\nH2T Voice\nhold Space to speak\n'
                continue
              fi
              printf '\033[2J\033[H──────────── H2T Voice ─\r\n❯ bridge partial\r\n────────────\r\n● REC · tap to send'
              IFS= read -r -n 1 stop || exit 0
              printf '\033[2J\033[HWorking\r\n'
              provider=$(/usr/bin/plutil -extract provider raw "$control")
              mode=$(/usr/bin/plutil -extract mode raw "$control")
              if [ "$provider" = "claude" ] && [ "$mode" != "raw" ]; then
                printf '{"prompt":"bridge smoke transcript","inlineRefinement":true,"mode":"%s"}' "$mode" > "$capture"
                if [ "$mode" = "concise" ]; then
                  printf '%s' '{"error":"rate_limit","text":"Never insert this"}' > "$refinement"
                  continue
                fi
                if [ "$mode" = "developerPrompt" ]; then printf 'not logged in; usage limit\r\n'; fi
                if [ "$mode" = "professional" ]; then /bin/sleep 3.5
                elif [ "$mode" = "polish" ]; then /bin/sleep 0.8
                else /bin/sleep 0.1; fi
                printf '%s' '{"text":"Bridge smoke transcript."}' > "$refinement"
              else
                printf '%s' '{"prompt":"bridge smoke transcript","inlineRefinement":false}' > "$capture"
              fi
            done
            """#
        try Data(script.utf8).write(to: fakeCLI)
        _ = chmod(fakeCLI.path, S_IRUSR | S_IWUSR | S_IXUSR)
        CLIPathResolver.executableOverrides[.claude] = fakeCLI

        // Reset after one successful cleanup so this bridge test exercises the
        // periodic context-reset path without running twenty model turns.
        var client = ClaudeVoiceSTTClient(contextResetInterval: 1, cleanupTimeoutOverride: 0.25)
        func run(mode: RefinementMode,
                 provider: RefinementProvider) -> (ClaudeVoiceCompletion?, String?) {
            var result: ClaudeVoiceCompletion?
            var failure: String?
            var previewWasDelivered = false
            var livePreviewWasDelivered = false
            var recordingConfirmations = 0
            client.onReady = {
                precondition(recordingConfirmations == 0, "Do not cue before CLI REC is visible")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { client.finish() }
            }
            client.onRecordingConfirmed = { recordingConfirmations += 1 }
            client.onLiveTranscript = { partial in
                precondition(result == nil && !previewWasDelivered)
                precondition(partial == "bridge partial")
                livePreviewWasDelivered = true
                precondition(recordingConfirmations == 1, "Exactly one recording confirmation before live words")
            }
            client.onTranscriptFinalized = { transcript, inlineMode in
                precondition(result == nil, "Preview must arrive before completion")
                precondition(livePreviewWasDelivered, "Live preview must arrive while recording, before final hook")
                precondition(transcript == "bridge smoke transcript")
                precondition(inlineMode == (provider == .claude && mode.usesCLI ? mode : nil))
                previewWasDelivered = true
            }
            client.onComplete = {
                precondition(previewWasDelivered, "Raw text must be available before waiting for cleanup")
                result = $0
            }
            client.onFailure = { failure = $0 }
            client.start(language: "en", refinementMode: mode, refinementProvider: provider)

            let deadline = Date().addingTimeInterval(8)
            while result == nil, failure == nil, Date() < deadline {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
            }
            return (result, failure)
        }

        let raw = run(mode: .raw, provider: .codex)
        precondition(raw.1 == nil, raw.1 ?? "")
        precondition(raw.0?.transcript == "bridge smoke transcript")
        precondition(raw.0?.refinedText == nil)

        let inline = run(mode: .clean, provider: .claude)
        precondition(inline.1 == nil, inline.1 ?? "")
        precondition(inline.0?.transcript == "bridge smoke transcript")
        precondition(inline.0?.refinedText == "Bridge smoke transcript.")
        precondition(inline.0?.refinementMode == .clean)

        let afterReset = run(mode: .raw, provider: .codex)
        precondition(afterReset.1 == nil, afterReset.1 ?? "")
        precondition(afterReset.0?.transcript == "bridge smoke transcript")
        precondition(afterReset.0?.refinedText == nil)

        let started = Date()
        let timedOut = run(mode: .polish, provider: .claude)
        precondition(timedOut.0?.transcript == "bridge smoke transcript")
        precondition(timedOut.0?.refinedText == nil)
        precondition(timedOut.0?.refinementMessage?.contains("timed out") == true)
        precondition(Date().timeIntervalSince(started) < 0.8)
        let recovered = run(mode: .raw, provider: .codex)
        precondition(recovered.1 == nil, recovered.1 ?? "")
        precondition(recovered.0?.transcript == "bridge smoke transcript")
        precondition(recovered.0?.refinedText == nil)
        client.shutdown()
        let paths = try String(contentsOf: sessionLog, encoding: .utf8).split(separator: "\n").map(String.init)
        precondition(paths.count == 2 && Set(paths).count == 2,
                     "Recovery must use new hook files so late output cannot enter the next dictation")

        client = ClaudeVoiceSTTClient()
        let delayed = run(mode: .professional, provider: .claude)
        precondition(delayed.0?.refinedText != nil && delayed.0?.refinementMessage == nil,
                     "Production deadline must accept valid cleanup that arrives beyond the old three-second cutoff")
        let quotedError = run(mode: .developerPrompt, provider: .claude)
        precondition(quotedError.0?.refinedText != nil && quotedError.1 == nil,
                     "Words in the transcript must not be mistaken for account or usage errors")
        let serviceFailure = run(mode: .concise, provider: .claude)
        precondition(serviceFailure.0?.refinedText == nil)
        precondition(serviceFailure.0?.refinementMessage?.contains("usage limit") == true,
                     "Structured service failures must not wait for a cleanup timeout")
        client.shutdown()
    }
}
