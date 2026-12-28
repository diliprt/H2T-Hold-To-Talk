import Foundation
import CoreGraphics

/// What shows while you dictate.
enum PopupStyle: String, CaseIterable {
    case transcript, planet

    static let key = "popupStyle"

    static var current: PopupStyle {
        PopupStyle(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .transcript
    }

    var title: String {
        switch self {
        case .transcript: return "Transcript panel"
        case .planet:     return "Planet with moons"
        }
    }
}

/// The planet's colour. Automatic follows the system: white in dark mode,
/// orange in light mode.
enum PlanetTint: String, CaseIterable {
    case automatic, blue, orange, white

    enum Ink: Equatable { case blue, orange, white }

    static let key = "planetTint"

    static var current: PlanetTint {
        PlanetTint(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .automatic
    }

    var title: String {
        switch self {
        case .automatic: return "Automatic · white in dark mode, orange in light"
        case .blue:      return "Sky blue"
        case .orange:    return "Orange"
        case .white:     return "White"
        }
    }

    func ink(darkMode: Bool) -> Ink {
        switch self {
        case .automatic: return darkMode ? .white : .orange
        case .blue:      return .blue
        case .orange:    return .orange
        case .white:     return .white
        }
    }
}

/// Where the planet sits along the bottom of the screen.
enum PlanetPosition: String, CaseIterable {
    case left, centre, right

    static let key = "planetPosition"

    static var current: PlanetPosition {
        PlanetPosition(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .centre
    }

    var title: String {
        switch self {
        case .left:   return "Bottom left"
        case .centre: return "Bottom centre"
        case .right:  return "Bottom right"
        }
    }
}

/// Loudness from one microphone buffer. Only this number leaves the meter.
enum VoiceLevel {
    /// Below this a room's hum would keep the moons spinning.
    static let floor: Float = 0.05

    static func level(rms: Float) -> Float {
        // Ordinary speech into a laptop microphone has an RMS of about 0.01,
        // measured on real dictations; this puts it around the middle.
        let scaled = min(1, max(0, rms) * 40)
        return scaled < floor ? 0 : scaled
    }
}

/// A small planet with four moons in one plane, Jupiter-style. The moons drift
/// in silence and go round faster the louder you speak. Pure timing and
/// geometry; drawing lives in the view.
struct OrbitModel {
    enum Phase: Equatable { case listening, tidying, finishing }

    struct Moon {
        let distance: Double
        let speed: Double
        let radius: Double
        let offset: Double
    }

    /// Positions are in points from the planet's centre, y up.
    struct Body: Equatable {
        let x: Double
        let y: Double
        let radius: Double
        /// On the near side of the orbit, so drawn over the planet.
        let inFront: Bool
    }

    static let planetRadius = 9.0
    /// The orbit plane is seen nearly edge-on and slightly rolled.
    static let tilt = 0.22
    static let roll = -0.12
    static let moons = [
        Moon(distance: 14.25, speed: 1.3, radius: 1.5, offset: 0),
        Moon(distance: 18, speed: 1.0, radius: 1.65, offset: 1.7),
        Moon(distance: 22.5, speed: 0.75, radius: 2.1, offset: 3.4),
        Moon(distance: 27.75, speed: 0.55, radius: 1.8, offset: 5.0),
    ]
    /// Room for the widest orbit, and for the moons flying off at the end.
    static let size = CGSize(width: 108, height: 46)
    static let finishDuration = 0.45
    /// While the text is being tidied there is no voice to follow: a steady pace.
    static let tidyingEnergy = 0.55

    private(set) var angle = 0.0
    /// Smoothed voice level, 0…1.
    private(set) var energy = 0.0
    /// Progress of the closing flourish, 0…1.
    private(set) var finish = 0.0
    private var clock = 0.0

    /// Radians per second: a gentle turn in silence, a blur at full voice.
    static func spin(for energy: Double) -> Double {
        0.625 + 8 * max(0, min(1, energy))
    }

    mutating func advance(by dt: Double, level: Double, phase: Phase) {
        guard dt > 0 else { return }
        let target: Double
        switch phase {
        case .listening: target = max(0, min(1, level))
        case .tidying:   target = Self.tidyingEnergy
        case .finishing: target = 0.9
        }
        // Eases toward the voice at the same rate whatever the frame rate.
        energy += (target - energy) * (1 - exp(-dt / 0.06))
        angle += Self.spin(for: energy) * dt
        clock += dt
        finish = phase == .finishing ? min(1, finish + dt / Self.finishDuration) : 0
    }

    /// How opaque everything is: fades out during the flourish.
    var fade: Double { 1 - finish }

    func planetScale(phase: Phase) -> Double {
        let breath = phase == .tidying ? 0.06 * sin(clock * 8.8) : 0
        return 1 + 0.05 * energy + breath
    }

    func bodies() -> [Body] {
        let spread = 1 + 0.6 * finish
        let c = cos(Self.roll), s = sin(Self.roll)
        return Self.moons.map { moon in
            let phi = angle * moon.speed + moon.offset
            let x = moon.distance * spread * cos(phi)
            let y = moon.distance * spread * Self.tilt * sin(phi)
            // The near half of the orbit is the lower half on screen.
            return Body(x: x * c - y * s, y: -(x * s + y * c), radius: moon.radius, inFront: sin(phi) >= 0)
        }
    }

    /// Beside the Dock, level with it: just past its right end, or just before
    /// its left end. Nil when the Dock is not along the bottom of this screen
    /// or there is no room, and the corner is used instead.
    static func frame(beside dock: CGRect, on screen: CGRect, size: CGSize = OrbitModel.size,
                      position: PlanetPosition, gap: CGFloat = 4) -> CGRect? {
        guard position != .centre, dock.width > dock.height, dock.width < screen.width * 0.98,
              dock.minY < screen.minY + screen.height * 0.25, dock.maxX <= screen.maxX + 1,
              dock.minX >= screen.minX - 1 else { return nil }
        // Always full size, centred in the space between the Dock's end and
        // the screen edge. The window is clear and takes no clicks, so its
        // empty margins may overlap the Dock; only the planet has to fit.
        let room = position == .right ? screen.maxX - dock.maxX : dock.minX - screen.minX
        guard room >= planetRadius * 2 + 8 else { return nil }
        let wide = room >= size.width + 2 * gap
        let centreX = position == .right
            ? (wide ? dock.maxX + gap + size.width / 2 : dock.maxX + room / 2)
            : (wide ? dock.minX - gap - size.width / 2 : dock.minX - room / 2)
        let y = max(screen.minY + 2, dock.midY - size.height / 2)
        return CGRect(x: (centreX - size.width / 2).rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    /// Along the bottom of the usable screen, just above the Dock when it is
    /// there: centred, or tucked into a corner with a small margin.
    static func frame(in visible: CGRect, size: CGSize = OrbitModel.size, lift: CGFloat = 10,
                      position: PlanetPosition = .centre, margin: CGFloat = 16) -> CGRect {
        let x: CGFloat
        switch position {
        case .left:   x = visible.minX + margin
        case .centre: x = visible.midX - size.width / 2
        case .right:  x = visible.maxX - size.width - margin
        }
        return CGRect(x: x.rounded(),
               y: (visible.minY + lift).rounded(),
               width: size.width, height: size.height)
    }
}
