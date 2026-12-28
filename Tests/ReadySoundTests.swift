import Cocoa

@main struct ReadySoundTests {
    static func main() {
        var played: [String] = []
        let player = ReadySoundPlayer { url, volume in
            precondition(volume == 0.5)
            played.append(url.lastPathComponent)
        }
        player.play(.off)
        precondition(played.isEmpty, "Off must never play")
        for option in ReadySound.allCases where option != .off {
            let url = option.url!
            precondition(FileManager.default.fileExists(atPath: url.path))
            precondition(NSSound(contentsOf: url, byReference: true) != nil, "Installed sound must decode")
            player.play(option)
        }
        precondition(played == ["Tink.aiff", "Pop.aiff", "Ping.aiff", "Glass.aiff",
                                "Bottle.aiff", "Blow.aiff", "Frog.aiff", "Funk.aiff", "Hero.aiff",
                                "Morse.aiff", "Purr.aiff", "Submarine.aiff", "Sosumi.aiff", "Basso.aiff"])
        player.play(.off)
        precondition(played.count == 14)
        precondition(ReadySound(rawValue: "fluid0") == nil)
        precondition(ReadySound(rawValue: "tink") == .tink)
        print("✓ ready sound: fourteen decodable cues, preview selection and Off (no speaker playback in tests)")
    }
}
