import Foundation

@main
struct ClaudeLivePreviewTests {
    static func main() {
        var screen = ClaudeLivePreview()
        screen.feed("Welcome\r\n────────────\r\n❯ \r\n────────────\r\n● REC · tap to send")
        precondition(screen.transcript == nil)
        precondition(screen.recordingActive, "REC can confirm recording before the first word")
        screen.feed("\u{1b}[3;3H\u{1b}[2msend the proposal\u{1b}[0m")
        precondition(screen.transcript == "send the proposal")
        screen.feed("\u{1b}[3;3H\u{1b}[Ksend the updated proposal")
        precondition(screen.transcript == "send the updated proposal")
        // ANSI sequences, not just UTF-8, may be split across reads.
        screen.feed("\u{1b}[")
        screen.feed("3;3H\u{1b}[Khello")
        precondition(screen.transcript == "hello")
        screen.feed("\u{1b}[5;1H\u{1b}[Kready")
        precondition(screen.transcript == nil, "No live preview outside active voice footer")
        precondition(!screen.recordingActive)
        screen.feed("\u{1b}[2J\u{1b}[HAssistant says ❯ hello\r\n● REC · tap to send")
        precondition(screen.transcript == nil, "Do not extract conversation output")
        screen.feed("\u{1b}[2J\u{1b}[H────────────\r\n❯ hello\r\n  from a wrapped line\r\n────────────\r\n● REC · tap to send")
        precondition(screen.transcript == "hello from a wrapped line")
        screen.feed("\u{1b}]0;not transcript\u{7}")
        precondition(screen.transcript == "hello from a wrapped line")
        screen.feed("\u{1b}[2J\u{1b}[H────────────\r\n❯ 你好世界\r\n────────────\r\n● REC · tap to send")
        precondition(screen.transcript == "你好世界")
        // Actual installed CLI layout: session name interrupts the top border.
        screen.feed("\u{1b}[2J\u{1b}[H──────────────────── H2T Voice ─\r\n❯\u{00a0}H2T preview probe sample\r\n─────────────────────────────────\r\n● REC · tap to send")
        precondition(screen.transcript == "H2T preview probe sample")
        // Keep rejecting arbitrary prose that merely mentions the session name.
        screen.feed("\u{1b}[1;1H\u{1b}[KText about H2T Voice")
        precondition(screen.transcript == nil)
        // Charset selection (tput sgr0) must not leak its final byte as text.
        screen.feed("\u{1b}[2J\u{1b}[H────────────\r\n❯ \u{1b}(B\u{1b}[m\r\n────────────\r\n● REC · tap to send")
        precondition(screen.transcript == nil, "ESC ( B must not render a B")
        screen.feed("\u{1b}[2;3H\u{1b}(Bhello\u{1b}(B\u{1b}[m")
        precondition(screen.transcript == "hello")
        // Claude Code sends kitty keyboard queries (ESC[?u, ESC[<u). They are
        // not "restore cursor"; obeying them drew REC rows above the prompt.
        screen.feed("\u{1b}[2J\u{1b}[H\u{1b}7header\r\n────────────\r\n❯ \r\n────────────\r\nfooter")
        screen.feed("\r\u{1b}[2A\u{1b}[?u\u{1b}[<u\u{1b}[2B\r\u{1b}[20C● REC · tap to send")
        precondition(screen.recordingActive, "Private-mode CSI u must not move the cursor")
        screen.feed("\u{1b}[2A\r\u{1b}[2Ckitty safe")
        precondition(screen.transcript == "kitty safe")
        var decoder = CLIUTF8Decoder()
        let unicode = "❯ café 你好"
        var decoded = ""
        for byte in unicode.utf8 { decoded += decoder.decode(Data([byte])) }
        precondition(decoded == unicode)
        print("✓ Claude live preview parser tests passed (simulated terminal frames)")
    }
}
