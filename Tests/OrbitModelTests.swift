import Foundation
import CoreGraphics

/// Timing and geometry only: nothing here opens a window or a microphone.
@main
struct OrbitModelTests {
    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        print("✓ \(message)")
    }

    private static func run(_ model: inout OrbitModel, seconds: Double, level: Double, phase: OrbitModel.Phase) {
        for _ in 0..<Int((seconds * 60).rounded()) { model.advance(by: 1.0 / 60, level: level, phase: phase) }
    }

    static func main() {
        testSettings()
        testVoiceLevel()
        testSpin()
        testMoons()
        testPhases()
        testPlacement()
        print("✓ orbit model tests passed")
    }

    private static func testSettings() {
        expect(PopupStyle(rawValue: "") == nil && PopupStyle.allCases.first == .transcript,
               "the transcript panel stays the default style")
        expect(PlanetTint.automatic.ink(darkMode: true) == .white, "automatic is white in dark mode")
        expect(PlanetTint.automatic.ink(darkMode: false) == .orange, "automatic is orange in light mode")
        expect(PlanetTint.orange.ink(darkMode: true) == .orange && PlanetTint.white.ink(darkMode: false) == .white,
               "a chosen colour holds in either mode")
    }

    private static func testVoiceLevel() {
        expect(VoiceLevel.level(rms: 0) == 0, "silence is zero")
        expect(VoiceLevel.level(rms: 0.001) == 0, "room hum stays under the floor")
        expect(VoiceLevel.level(rms: 0.012) > 0.4, "ordinary speech lands mid-range")
        expect(PlanetTint.blue.ink(darkMode: true) == .blue && PlanetTint.blue.ink(darkMode: false) == .blue,
               "sky blue holds in either mode")
        expect(VoiceLevel.level(rms: 5) == 1 && VoiceLevel.level(rms: -1) == 0, "the level stays between 0 and 1")
    }

    private static func testSpin() {
        expect(OrbitModel.spin(for: 0) > 0, "the moons still drift in silence")
        expect(OrbitModel.spin(for: 1) > OrbitModel.spin(for: 0.5) && OrbitModel.spin(for: 0.5) > OrbitModel.spin(for: 0),
               "louder is always faster")
        expect(OrbitModel.spin(for: 9) == OrbitModel.spin(for: 1) && OrbitModel.spin(for: -3) == OrbitModel.spin(for: 0),
               "speed is bounded")

        var quiet = OrbitModel(), loud = OrbitModel()
        run(&quiet, seconds: 2, level: 0, phase: .listening)
        run(&loud, seconds: 2, level: 1, phase: .listening)
        expect(loud.angle > quiet.angle * 5, "two seconds of speech carry the moons much further than silence")
        expect(loud.energy > 0.95 && quiet.energy < 0.01, "energy follows the voice")

        run(&loud, seconds: 1.5, level: 0, phase: .listening)
        expect(loud.energy < 0.05, "the moons slow again when you stop")

        var still = OrbitModel()
        still.advance(by: 0, level: 1, phase: .listening)
        expect(still.angle == 0 && still.energy == 0, "no time, no movement")

        var coarse = OrbitModel(), fine = OrbitModel()
        for _ in 0..<30 { coarse.advance(by: 1.0 / 30, level: 0.8, phase: .listening) }
        for _ in 0..<120 { fine.advance(by: 1.0 / 120, level: 0.8, phase: .listening) }
        expect(abs(coarse.energy - fine.energy) < 0.001, "the easing does not depend on the frame rate")
    }

    private static func testMoons() {
        var model = OrbitModel()
        expect(model.bodies().count == 4, "four moons")
        var sawFront = [false, false, false, false], sawBack = [false, false, false, false]
        var widest = 0.0, tallest = 0.0
        for _ in 0..<1200 {
            model.advance(by: 1.0 / 60, level: 1, phase: .listening)
            for (index, body) in model.bodies().enumerated() {
                if body.inFront { sawFront[index] = true } else { sawBack[index] = true }
                widest = max(widest, abs(body.x) + body.radius)
                tallest = max(tallest, abs(body.y) + body.radius)
                if body.inFront, abs(body.x) > 1 {
                    // Near side of a tilted orbit is the lower half, y up.
                    let unrolledY = body.y + body.x * sin(OrbitModel.roll)
                    if unrolledY > 0.5 { expect(false, "a near-side moon is drawn below the planet's middle") }
                }
            }
        }
        expect(!sawFront.contains(false) && !sawBack.contains(false), "every moon passes in front of and behind the planet")
        expect(widest <= Double(OrbitModel.size.width) / 2, "the orbits fit the pop-up's width")
        expect(tallest <= Double(OrbitModel.size.height) / 2, "the orbits fit the pop-up's height")
        expect(OrbitModel.planetRadius * model.planetScale(phase: .listening) <= Double(OrbitModel.size.height) / 2,
               "the planet fits too")
        let distances = OrbitModel.moons.map(\.distance), speeds = OrbitModel.moons.map(\.speed)
        expect(distances == distances.sorted() && speeds == speeds.sorted(by: >), "nearer moons go round faster")
        expect(distances.first! > OrbitModel.planetRadius * 1.11 + 1.5, "the nearest moon clears the planet")
    }

    private static func testPhases() {
        var model = OrbitModel()
        run(&model, seconds: 2, level: 1, phase: .tidying)
        expect(abs(model.energy - OrbitModel.tidyingEnergy) < 0.02, "tidying is a steady pace, whatever the microphone hears")
        expect(model.finish == 0 && model.fade == 1, "nothing fades before the end")

        func reach(_ model: OrbitModel) -> Double {
            // Undo the squash of the tilted plane to get each moon's true distance.
            let c = cos(OrbitModel.roll), s = sin(OrbitModel.roll)
            return model.bodies().map { body -> Double in
                let x = body.x * c - body.y * s, y = (body.x * s + body.y * c) / OrbitModel.tilt
                return hypot(x, y)
            }.reduce(0, +)
        }
        let before = reach(model)
        run(&model, seconds: 0.2, level: 0, phase: .finishing)
        expect(model.finish > 0.3 && model.finish < 0.6 && model.fade < 0.7, "the closing flourish fades out")
        expect(reach(model) > before * 1.2, "and the moons fly outward as it does")
        run(&model, seconds: 0.4, level: 0, phase: .finishing)
        expect(model.finish == 1 && model.fade == 0, "and is over in under half a second")

        var widest = 0.0
        for body in model.bodies() { widest = max(widest, abs(body.x) + body.radius) }
        expect(widest <= Double(OrbitModel.size.width) / 2, "departing moons stay inside the pop-up")

        model.advance(by: 1.0 / 60, level: 0.5, phase: .listening)
        expect(model.finish == 0 && model.fade == 1, "a new dictation brings the planet straight back")
    }

    private static func testPlacement() {
        let visible = CGRect(x: 0, y: 80, width: 1512, height: 870)        // Dock takes the bottom 80 points
        let frame = OrbitModel.frame(in: visible)
        expect(abs(frame.midX - visible.midX) <= 0.5, "centred across the screen")
        expect(frame.minY == 90, "sits just above the Dock")
        expect(frame.size == OrbitModel.size, "at its own small size")

        let second = CGRect(x: 1512, y: 0, width: 1920, height: 1080)      // a second display, no Dock
        let other = OrbitModel.frame(in: second)
        expect(abs(other.midX - second.midX) <= 0.5 && other.minY == 10, "near the bottom edge where there is no Dock")

        let left = OrbitModel.frame(in: visible, position: .left), right = OrbitModel.frame(in: visible, position: .right)
        expect(left.minX == 16 && left.minY == 90, "bottom left keeps a small margin from the edge")
        expect(right.maxX == visible.maxX - 16 && right.minY == 90, "bottom right mirrors it")
        let rightNotice = OrbitModel.frame(in: second, size: CGSize(width: 440, height: 108), position: .right)
        expect(rightNotice.maxX == second.maxX - 16 && rightNotice.minX >= second.minX,
               "a notice in the corner stays on its own display")
        expect(PlanetPosition(rawValue: "") == nil && PlanetPosition.allCases.count == 3, "centre stays the default position")

        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let dock = CGRect(x: 400, y: 4, width: 712, height: 68)
        let besideRight = OrbitModel.frame(beside: dock, on: screen, position: .right)
        expect(besideRight?.minX == 1116 && besideRight?.size == OrbitModel.size && abs((besideRight?.midY ?? 0) - dock.midY) <= 0.5,
               "bottom right sits just past the Dock's right end, level with it")
        let besideLeft = OrbitModel.frame(beside: dock, on: screen, position: .left)
        expect(besideLeft?.maxX == 396, "bottom left sits just before its left end")
        let wide = CGRect(x: 55, y: 10, width: 1402, height: 74)
        let squeezed = OrbitModel.frame(beside: wide, on: screen, position: .right)
        expect(squeezed != nil && squeezed!.size == OrbitModel.size
               && abs(squeezed!.midX - (wide.maxX + screen.maxX) / 2) <= 0.5,
               "beside a wide Dock the planet keeps its size, centred in the gap by the Trash")
        expect(abs(squeezed!.midY - wide.midY) <= 1, "and stays level with the Dock")
        expect(OrbitModel.frame(beside: dock, on: screen, position: .centre) == nil, "centre stays above the Dock")
        expect(OrbitModel.frame(beside: CGRect(x: 4, y: 200, width: 68, height: 600), on: screen, position: .right) == nil,
               "a Dock on the side falls back to the corner")
        expect(OrbitModel.frame(beside: CGRect(x: 20, y: 4, width: 1472, height: 68), on: screen, position: .right) == nil,
               "a Dock with no room beside it falls back to the corner")
        expect(OrbitModel.frame(beside: CGRect(x: 1700, y: 4, width: 700, height: 68), on: screen, position: .right) == nil,
               "a Dock on another display falls back to the corner")

        let notice = OrbitModel.frame(in: visible, size: CGSize(width: 440, height: 108))
        expect(abs(notice.midX - visible.midX) <= 0.5 && notice.minY == 90, "a notice appears in the same place")
    }
}
