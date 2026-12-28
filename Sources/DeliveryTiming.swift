import Foundation

/// The target app can settle while cloud transcription/cleanup is finishing.
/// Only wait for any remainder, rather than paying another fixed delay after it.
enum DeliveryTiming {
    static func remainingSettle(after elapsed: TimeInterval, clicked: Bool) -> TimeInterval {
        max(0, (clicked ? 0.22 : 0.02) - elapsed)
    }
}

/// Windows that show another computer's screen. A ⌘V sent into one is pasted on
/// the far machine from its own clipboard, which only catches up with ours once
/// the viewer's shared clipboard has synced — so pasting needs a longer wait,
/// and putting the old clipboard back would race that sync.
enum RemoteScreen {
    static let bundleIDs: Set<String> = [
        "com.apple.ScreenSharing",
        "com.apple.RemoteDesktop",
    ]

    static func isRemote(_ bundleID: String?) -> Bool {
        bundleID.map(bundleIDs.contains) ?? false
    }

    /// Wait between putting text on the clipboard and pressing ⌘V.
    static func pasteDelay(remote: Bool) -> TimeInterval {
        remote ? 0.4 : 0.06
    }
}
