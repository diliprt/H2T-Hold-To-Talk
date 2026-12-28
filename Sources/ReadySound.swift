import Cocoa

enum ReadySound: String, CaseIterable {
    case off, tink, pop, ping, glass
    case bottle, blow, frog, funk, hero, morse, purr, submarine, sosumi, basso
    var title: String {
        switch self {
        case .off: return "Off"
        case .tink: return "Tink · light tick"
        case .pop: return "Pop · soft bubble"
        case .ping: return "Ping · clear tone"
        case .glass: return "Glass · gentle chime"
        case .bottle: return "Bottle · hollow knock"
        case .blow: return "Blow · soft whoosh"
        case .frog: return "Frog · short croak"
        case .funk: return "Funk · low thump"
        case .hero: return "Hero · rising fanfare"
        case .morse: return "Morse · quick beep"
        case .purr: return "Purr · low rumble"
        case .submarine: return "Submarine · sonar ping"
        case .sosumi: return "Sosumi · classic Mac"
        case .basso: return "Basso · deep tone"
        }
    }
    var url: URL? {
        guard self != .off else { return nil }
        return URL(fileURLWithPath: "/System/Library/Sounds/\(rawValue.capitalized).aiff")
    }
}

final class ReadySoundPlayer {
    private var sound: NSSound?
    private let preview: ((URL, Float) -> Void)?
    init(preview: ((URL, Float) -> Void)? = nil) {
        self.preview = preview
    }
    func stop() { sound?.stop(); sound = nil }
    func play(_ choice: ReadySound) {
        stop()
        guard let url = choice.url else { return }
        if let preview { preview(url, 0.5); return }
        guard let sound = NSSound(contentsOf: url, byReference: true) else { return }
        sound.volume = 0.5
        self.sound = sound
        sound.play()
    }
}
