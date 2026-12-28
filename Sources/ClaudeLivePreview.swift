import Foundation

/// Display-only mirror of the CLI's current prompt. This is not a supported
/// transcription event API: if its TUI layout changes, extraction fails closed.
/// Never use this text directly for insertion, history, or dictionary learning.
/// Optional cleanup drafts must match the complete authoritative final transcript
/// before reuse; clipping, redraws and corrections otherwise fall back to final cleanup.
struct ClaudeLivePreview {
    private let width = 120
    private let height = 40
    private var cells = Array(repeating: Array(repeating: "", count: 120), count: 40)
    private var row = 0
    private var column = 0
    private var saved = (0, 0)
    private var escape = ""
    private var inOSC = false
    private var oscEscape = false

    mutating func feed(_ text: String) {
        for scalar in text.unicodeScalars {
            if inOSC {
                if scalar.value == 7 || (oscEscape && scalar == "\\") { inOSC = false }
                oscEscape = scalar.value == 27
                continue
            }
            if !escape.isEmpty {
                escape.unicodeScalars.append(scalar)
                if escape == "\u{1b}]" { escape = ""; inOSC = true; continue }
                if escape == "\u{1b}[" { continue }
                if escape.hasPrefix("\u{1b}[") {
                    if (0x40...0x7e).contains(scalar.value) {
                        command(String(escape.dropFirst(2).dropLast()), scalar)
                        escape = ""
                    } else if escape.count > 128 { escape = "" }
                } else {
                    // ESC ( B and similar charset selections carry one more
                    // byte; treating it as text drew a stray "B" in the prompt.
                    if escape.unicodeScalars.count == 2, (0x20...0x2f).contains(scalar.value) { continue }
                    if escape.unicodeScalars.count == 2, scalar == "7" { saved = (row, column) }
                    if escape.unicodeScalars.count == 2, scalar == "8" { (row, column) = saved }
                    escape = ""
                }
                continue
            }
            switch scalar.value {
            case 27: escape = "\u{1b}"
            case 13: column = 0
            case 10: advanceLine()
            case 8: column = max(0, column - 1)
            case 9: column = min(width - 1, ((column / 8) + 1) * 8)
            case 0...31, 127: break
            default:
                if CharacterSet.nonBaseCharacters.contains(scalar), column > 0 {
                    cells[row][min(column - 1, width - 1)].unicodeScalars.append(scalar)
                    continue
                }
                if column >= width { column = 0; advanceLine() }
                cells[row][column] = String(scalar)
                let wide = scalar.value >= 0x1100 && (
                    (0x2e80...0xa4cf).contains(scalar.value)
                    || (0xac00...0xd7a3).contains(scalar.value)
                    || (0xf900...0xfaff).contains(scalar.value)
                    || (0xff01...0xff60).contains(scalar.value)
                    || scalar.value >= 0x1f300)
                if wide, column + 1 < width { cells[row][column + 1] = "\u{0}" }
                column += wide ? 2 : 1
            }
        }
    }

    private mutating func advanceLine() {
        row += 1
        if row >= height { cells.removeFirst(); cells.append(Array(repeating: "", count: width)); row = height - 1 }
    }

    private mutating func command(_ arguments: String, _ final: Unicode.Scalar) {
        // Private-mode sequences such as the kitty keyboard query ESC[?u or
        // ESC[<u share final bytes with cursor commands. Treating them as
        // "restore cursor" sent later relative moves to the wrong rows.
        if let marker = arguments.unicodeScalars.first, "?<>=".unicodeScalars.contains(marker) { return }
        let values = arguments.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        let first = values.first ?? 0
        let amount = max(1, min(first, height * width))
        switch final {
        case "A": row = max(0, row - amount)
        case "B": row = min(height - 1, row + amount)
        case "C": column = min(width - 1, column + amount)
        case "D": column = max(0, column - amount)
        case "E": row = min(height - 1, row + amount); column = 0
        case "F": row = max(0, row - amount); column = 0
        case "G": column = min(width - 1, amount - 1)
        case "d": row = min(height - 1, amount - 1)
        case "H", "f":
            row = min(height - 1, max(0, first - 1))
            column = min(width - 1, max(0, (values.count > 1 ? values[1] : 1) - 1))
        case "K":
            let start = first == 0 ? min(column, width - 1) : 0
            let end = first == 1 ? min(column, width - 1) : width - 1
            for index in start...end { cells[row][index] = "" }
        case "J":
            if first == 2 || first == 3 {
                cells = Array(repeating: Array(repeating: "", count: width), count: height)
            } else if first == 0 {
                for index in min(column, width - 1)..<width { cells[row][index] = "" }
                if row + 1 < height { for index in (row + 1)..<height { cells[index] = Array(repeating: "", count: width) } }
            }
        case "s": saved = (row, column)
        case "u": (row, column) = saved
        default: break // Colors and cursor visibility do not change prompt text.
        }
    }

    var renderedLines: [String] {
        cells.map { $0.map { $0 == "\u{0}" ? "" : ($0.isEmpty ? " " : $0) }.joined()
            .trimmingCharacters(in: .whitespaces) }
    }

    private var promptBounds: (lines: [String], prompt: Int, bottom: Int)? {
        let lines = renderedLines
        // Require the active voice footer and a bounded prompt box, not an
        // arbitrary ❯ in old conversation output or a workspace trust dialog.
        guard let footer = lines.lastIndex(where: { $0.contains("REC") && $0.contains("tap to send") }),
              let bottom = (0..<footer).last(where: { Self.isRule(lines[$0]) }),
              let prompt = (0..<bottom).last(where: { lines[$0].hasPrefix("❯") }),
              let top = (0..<prompt).last(where: { Self.isPromptTop(lines[$0]) }),
              prompt == top + 1 else { return nil }
        return (lines, prompt, bottom)
    }

    /// The CLI's active REC indicator is visible, even before any spoken text.
    var recordingActive: Bool { promptBounds != nil }

    var transcript: String? {
        guard let (lines, prompt, bottom) = promptBounds else { return nil }
        var pieces = [String(lines[prompt].dropFirst()).trimmingCharacters(in: .whitespaces)]
        if prompt + 1 < bottom { pieces += lines[(prompt + 1)..<bottom] }
        let text = pieces.filter { !$0.isEmpty }.joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000 else { return nil }
        return text
    }

    /// Layout of the bottom of the screen for diagnostics, with every word that
    /// is not a known CLI label masked so no dictated text reaches the log.
    var layoutSignature: String {
        let labels: Set<String> = ["REC", "·", "tap", "to", "send", "H2T", "Voice", "Voice:",
                                   "processing…", "esc", "interrupt", "❯", "⏺", "⏵⏵", "Ctrl+Y",
                                   "paste", "deleted", "text", "hold", "Space", "speak", "No", "speech",
                                   "detected.", "Try", "medium", "/effort", "don't", "ask", "on"]
        let lines = renderedLines
        guard let last = lines.lastIndex(where: { !$0.isEmpty }) else { return "empty" }
        return lines[max(0, last - 9)...last].enumerated().map { offset, line in
            if line.isEmpty { return "_" }
            if Self.isRule(line) { return "RULE" }
            if Self.isPromptTop(line) { return "RULE[H2T Voice]" }
            let masked = line.split(separator: " ").map { word -> String in
                let token = String(word)
                if labels.contains(token) { return token }
                if token.hasPrefix("❯") { return "❯w" }
                return "w"
            }
            var compact: [String] = []
            for token in masked where !(token == "w" && compact.last == "w+") {
                if token == "w", compact.last == "w" { compact[compact.count - 1] = "w+" } else { compact.append(token) }
            }
            return compact.joined(separator: " ")
        }.joined(separator: " | ")
    }

    private static func isRule(_ line: String) -> Bool {
        line.count >= 5 && line.allSatisfy { "─━—-".contains($0) }
    }

    private static func isPromptTop(_ line: String) -> Bool {
        if isRule(line) { return true }
        // Claude 2.1.267 inserts --name into the top rule. Verified with a real
        // no-audio PTY probe; the previous plain-rule-only check rejected it.
        guard line.contains("H2T Voice") else { return false }
        let border = line.replacingOccurrences(of: "H2T Voice", with: "")
            .filter { !$0.isWhitespace }
        return isRule(border)
    }
}

/// PTY reads may split a Unicode character between chunks.
struct CLIUTF8Decoder {
    private var pending: [UInt8] = []
    mutating func decode(_ data: Data) -> String {
        let bytes = pending + data
        pending = []
        guard !bytes.isEmpty else { return "" }
        var start = bytes.count - 1
        while start > 0 && bytes[start] & 0xc0 == 0x80 { start -= 1 }
        let lead = bytes[start]
        let expected = lead & 0xf8 == 0xf0 ? 4 : (lead & 0xf0 == 0xe0 ? 3 : (lead & 0xe0 == 0xc0 ? 2 : 1))
        if expected > bytes.count - start {
            pending = Array(bytes[start...])
            return String(decoding: bytes[..<start], as: UTF8.self)
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
