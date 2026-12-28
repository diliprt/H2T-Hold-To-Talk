import Cocoa
import AVFoundation

/// Measures how loud the microphone is, for the planet pop-up. Nothing is
/// recorded, kept or sent: each buffer is reduced to one number and dropped.
///
/// The voice engine has its own microphone session; this is a second listener
/// that runs only while the planet is the chosen style and a dictation is on.
final class VoiceLevelMeter {
    var onLevel: (Float) -> Void = { _ in }

    private var engine: AVAudioEngine?
    private var generation = 0
    // Numbers only, for the log: did the meter hear anything, and how loud.
    private var buffers = 0
    private var total: Float = 0
    private var peak: Float = 0
    private var running = false
    /// What the last finished run heard, for telling a silent microphone apart.
    private(set) var lastBuffers = 0
    private(set) var lastPeak: Float = 0
    private let queue = DispatchQueue(label: "io.github.diliprt.h2t.level-meter", qos: .utility)

    /// Starting an audio engine can take a moment, so it happens off the main
    /// thread and never holds up the start of a dictation.
    func start() {
        dispatchPrecondition(condition: .onQueue(.main))
        generation += 1
        let run = generation
        buffers = 0
        total = 0
        peak = 0
        lastBuffers = 0
        lastPeak = 0
        running = true
        queue.async { [weak self] in
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.inputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { return }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
                let count = Int(buffer.frameLength)
                var sum: Float = 0
                for index in 0..<count {
                    let sample = channels[0][index]
                    sum += sample * sample
                }
                let level = VoiceLevel.level(rms: sqrt(sum / Float(count)))
                DispatchQueue.main.async {
                    guard let self, self.generation == run else { return }
                    self.buffers += 1
                    self.total += level
                    self.peak = max(self.peak, level)
                    self.onLevel(level)
                }
            }
            engine.prepare()
            do {
                try engine.start()
            } catch {
                input.removeTap(onBus: 0)
                Log.write("level meter unavailable")
                return
            }
            DispatchQueue.main.async {
                guard let self, self.generation == run else {
                    // Stopped again before the engine came up.
                    input.removeTap(onBus: 0)
                    engine.stop()
                    return
                }
                self.engine = engine
            }
        }
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        generation += 1
        if running {
            running = false
            lastBuffers = buffers
            lastPeak = peak
            Log.write(String(format: "level_meter buffers=%d mean=%.2f peak=%.2f",
                             buffers, buffers > 0 ? total / Float(buffers) : 0, peak))
        }
        if let engine {
            self.engine = nil
            queue.async {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
            }
        }
        onLevel(0)
    }
}

/// Draws the planet and its moons, and keeps them moving.
final class OrbitView: NSView {
    var onFinished: () -> Void = {}

    private var model = OrbitModel()
    private var phase = OrbitModel.Phase.listening
    private var level = 0.0
    private var timer: Timer?
    private var lastTick: CFTimeInterval = 0

    override var isOpaque: Bool { false }

    func begin(_ phase: OrbitModel.Phase) {
        self.phase = phase
        if phase != .listening { level = 0 }
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        needsDisplay = true
    }

    func setLevel(_ level: Float) {
        self.level = Double(level)
    }

    /// The closing flourish: the moons fly outward and everything fades.
    func finish() {
        guard timer != nil, phase != .finishing else { return }
        phase = .finishing
    }

    func halt() {
        timer?.invalidate()
        timer = nil
        model = OrbitModel()
        level = 0
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(0.05, now - lastTick)
        lastTick = now
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Nothing moves; the planet simply shows and goes.
            if phase == .finishing { halt(); onFinished() }
            return
        }
        model.advance(by: dt, level: level, phase: phase)
        needsDisplay = true
        if phase == .finishing, model.finish >= 1 {
            halt()
            onFinished()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let ink = PlanetTint.current.ink(darkMode: dark)
        let orange = NSColor(srgbRed: 1, green: 0.541, blue: 0.239, alpha: 1)
        // White would vanish on a light screen: the planet gets a hairline and
        // the moons go grey.
        let whiteOnLight = ink == .white && !dark
        // The pale blue would wash out on a light screen, so it deepens there.
        let blue = dark ? NSColor(srgbRed: 0.561, green: 0.882, blue: 1, alpha: 1)
                        : NSColor(srgbRed: 0.118, green: 0.525, blue: 0.722, alpha: 1)
        let planetColor: NSColor = ink == .orange ? orange : (ink == .blue ? blue : .white)
        let moonColor: NSColor = ink == .orange ? orange : (ink == .blue ? blue
            : (whiteOnLight ? NSColor(srgbRed: 0.533, green: 0.529, blue: 0.502, alpha: 1) : .white))

        let centre = NSPoint(x: bounds.midX, y: bounds.midY)
        let fade = CGFloat(model.fade)
        let bodies = model.bodies()
        // Beside a wide Dock the window is smaller than full size; everything scales with it.
        let scale = bounds.width / OrbitModel.size.width

        func drawMoons(inFront: Bool) {
            for body in bodies where body.inFront == inFront {
                let radius = max(0.9, CGFloat(body.radius) * (inFront ? 1 : 0.85) * scale)
                moonColor.withAlphaComponent((inFront ? 0.95 : 0.45) * fade).setFill()
                NSBezierPath(ovalIn: NSRect(x: centre.x + CGFloat(body.x) * scale - radius,
                                            y: centre.y + CGFloat(body.y) * scale - radius,
                                            width: radius * 2, height: radius * 2)).fill()
            }
        }

        drawMoons(inFront: false)
        let radius = CGFloat(OrbitModel.planetRadius * model.planetScale(phase: phase)) * scale
        let planet = NSBezierPath(ovalIn: NSRect(x: centre.x - radius, y: centre.y - radius,
                                                 width: radius * 2, height: radius * 2))
        planetColor.withAlphaComponent(fade).setFill()
        planet.fill()
        if whiteOnLight {
            NSColor.black.withAlphaComponent(0.25 * fade).setStroke()
            planet.lineWidth = 0.5
            planet.stroke()
        }
        drawMoons(inFront: true)
    }
}

/// The planet's own tiny window: bottom centre, just above the Dock, and
/// transparent to the mouse so it never takes a click meant for an app.
final class OrbitHUD {
    private var panel: NSPanel?
    private let view = OrbitView()
    private(set) var isShowing = false

    init() {
        view.onFinished = { [weak self] in self?.hideNow() }
    }

    func show(_ phase: OrbitModel.Phase) {
        let panel = ensurePanel()
        panel.setFrame(Self.placement(), display: false)
        view.begin(phase)
        panel.orderFrontRegardless()
        isShowing = true
    }

    func setLevel(_ level: Float) {
        guard isShowing else { return }
        view.setLevel(level)
    }

    /// `flourish` lets the moons fly off first, which is how a finished
    /// dictation says "done" without a word.
    func dismiss(flourish: Bool) {
        guard isShowing else { return }
        if flourish, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            view.finish()
        } else {
            hideNow()
        }
    }

    /// Left and right sit beside the Dock when it can be found along the
    /// bottom of the screen in use; otherwise in that bottom corner.
    static func placement() -> NSRect {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            return NSRect(origin: .zero, size: OrbitModel.size)
        }
        let position = PlanetPosition.current
        if let dock = dockFrame(),
           let beside = OrbitModel.frame(beside: dock, on: screen.frame, position: position) {
            return beside
        }
        return OrbitModel.frame(in: screen.visibleFrame, position: position)
    }

    /// The Dock's visible bar, in Cocoa screen coordinates. The system does not
    /// publish it, so it is read through Accessibility, which H2T already has.
    static func dockFrame() -> NSRect? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let primary = NSScreen.screens.first else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return nil }
        for child in children {
            var roleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &roleRef)
            guard roleRef as? String == kAXListRole else { continue }
            var positionRef: CFTypeRef?, sizeRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &positionRef) == .success,
                  AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sizeRef) == .success,
                  let positionValue = positionRef, let sizeValue = sizeRef,
                  CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID()
            else { continue }
            var origin = CGPoint.zero, size = CGSize.zero
            // swiftlint:disable:next force_cast
            guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
                  // swiftlint:disable:next force_cast
                  AXValueGetValue(sizeValue as! AXValue, .cgSize, &size), size.width > 0 else { continue }
            // Accessibility measures from the top of the main display.
            return NSRect(x: origin.x, y: primary.frame.maxY - origin.y - size.height,
                          width: size.width, height: size.height)
        }
        return nil
    }

    private func hideNow() {
        view.halt()
        panel?.orderOut(nil)
        isShowing = false
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: OrbitModel.size),
                            styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered,
                            defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = view
        self.panel = panel
        return panel
    }

    /// For the self-test: the planet as drawn right now, enlarged on a plain
    /// backdrop so it can be looked at.
    func snapshot(to path: String, dark: Bool, scale: CGFloat = 6) -> Bool {
        let panel = ensurePanel()
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = NSSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        (dark ? NSColor(srgbRed: 0.09, green: 0.09, blue: 0.10, alpha: 1)
              : NSColor(srgbRed: 0.925, green: 0.918, blue: 0.894, alpha: 1)).setFill()
        NSRect(origin: .zero, size: size).fill()
        let enlarge = NSAffineTransform()
        enlarge.scale(by: scale)
        enlarge.concat()
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}
