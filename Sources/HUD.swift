import Cocoa

/// The corner surface. Always present, never takes focus.
///
/// Position is an anchor on the panel's bottom-right corner, stored and clamped
/// to the screen it lives on. It does not follow the mouse and it does not follow
/// the frontmost window — earlier it chased whichever screen the cursor was on,
/// which is what made it wander. Drag it anywhere; it stays put.
final class HUD {

    enum State {
        case idle
        case listening
        case processing(String)
        case delivered(String?)
        case deliveredRaw(String?)
        case notice(String)
    }

    private var panel: NSPanel?
    private let content = HUDView()
    /// The planet pop-up, when that style is chosen.
    let orbit = OrbitHUD()
    private var collapseWork: DispatchWorkItem?
    private var state: State = .idle
    private var targetOverrideUntil: Date?

    private let compactSize = NSSize(width: 30, height: 30)
    private let expandedSize = NSSize(width: 440, height: 108)
    private let margin: CGFloat = 14


    var onClick: () -> Void = {}
    var listeningHint: String = "Listening… stop to see the transcript" {
        didSet { content.listeningHint = listeningHint }
    }

    /// When off, the pill is gone entirely while idle — the session bar still
    /// appears for the duration of a dictation, and the menu-bar item and trigger
    /// key are untouched.
    var showsIdlePill = true {
        didSet {
            guard oldValue != showsIdlePill else { return }
            if case .idle = state { apply(.idle, animated: false) }
        }
    }

    func install() {
        _ = ensurePanel()
        content.onClick = { [weak self] in self?.onClick() }
        content.onMoved = { [weak self] rect in self?.snapToEdge(from: rect) }
        apply(.idle, animated: false)
    }

    /// Re-place the panel on the desktop that just became active.
    private func handleSpaceChange() {
        guard let panel else { return }
        if case .idle = state, !showsIdlePill {
            panel.orderOut(nil)
            return
        }
        if planetStandsIn { return }
        panel.setFrame(frame(compact: isCompactState), display: false)
        panel.orderFrontRegardless()
    }

    private var isCompactState: Bool {
        if case .idle = state { return true }
        return false
    }

    /// The planet stands in for the panel while a dictation is under way.
    /// Anything that has to be read — a notice, raw text after a failed
    /// cleanup — still uses the panel.
    private var planetStandsIn: Bool {
        guard PopupStyle.current == .planet else { return false }
        switch state {
        case .listening, .processing, .delivered: return true
        case .idle, .deliveredRaw, .notice:       return false
        }
    }

    func setCornerButton(visible: Bool) {
        showsIdlePill = visible
    }

    func apply(_ newState: State, animated: Bool = true) {
        collapseWork?.cancel()
        let wasStandingIn = planetStandsIn
        state = newState

        let panel = ensurePanel()
        content.apply(state: newState)

        if planetStandsIn {
            if case .delivered = newState {
                orbit.dismiss(flourish: true)
            } else if case .processing = newState {
                orbit.show(.tidying)
            } else {
                orbit.show(.listening)
            }
            panel.orderOut(nil)
            return
        }
        // Back to rest after a dictation: the moons fly off. A notice replaces
        // the planet at once, so its words are not kept waiting.
        if case .idle = newState {
            orbit.dismiss(flourish: wasStandingIn)
        } else {
            orbit.dismiss(flourish: false)
        }

        let compact: Bool
        if case .idle = newState { compact = true } else { compact = false }

        // While anything other than the idle pill is showing, the panel must be
        // completely transparent to the mouse. Otherwise it eats the very click
        // that is meant to choose where the words go — and it sits in the corner,
        // right on top of most apps' input boxes.
        panel.ignoresMouseEvents = !compact

        // Position it either way, so it is already in the right place the moment a
        // session starts — but stay hidden if the idle pill is switched off.
        let target = frame(compact: compact)
        if compact && !showsIdlePill {
            panel.setFrame(target, display: false)
            panel.orderOut(nil)
            return
        }
        panel.orderFrontRegardless()

        // No stretching across the screen. The docked edge is already fixed by
        // frame(), so the panel simply appears at its size and cross-fades — a
        // sweeping resize reads as a tail dragging over whatever is underneath.
        // Native glass already defines its edge. A second window shadow makes
        // the transparent surface look like a heavy grey card.
        panel.hasShadow = false
        panel.setFrame(target, display: true)

        // Fade toward whatever alpha this state actually wants. Animating to 1
        // unconditionally made the resting pill fully opaque instead of faint.
        let resting = content.restingAlpha
        if animated, panel.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            content.alphaValue = max(0.25, resting * 0.45)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                content.animator().alphaValue = resting
            }
        } else {
            content.alphaValue = resting
        }
    }

    /// Amber pill = the keyboard trigger cannot work yet. Silent failure here is
    /// what makes a fresh install look broken.
    func setNeedsPermission(_ needed: Bool) {
        content.setNeedsPermission(needed)
        if case .idle = state { apply(.idle, animated: false) }
    }

    func update(text: String)      { content.setTranscript(text) }
    func update(level: Float) {
        content.setLevel(level)
        orbit.setLevel(level)
    }
    func update(elapsed: TimeInterval) { content.setElapsed(elapsed) }
    func update(target app: String?, icon: NSImage?) {
        guard Date() >= (targetOverrideUntil ?? .distantPast) else { return }
        content.setTarget(app, icon: icon)
    }

    /// Say something in the corner of the session bar for a moment, without
    /// leaving the listening state — the transcript keeps streaming underneath.
    func flashTarget(_ message: String, for seconds: TimeInterval = 2.5) {
        targetOverrideUntil = Date().addingTimeInterval(seconds)
        content.setTarget(message, icon: nil)
    }

    func collapse(after delay: TimeInterval) {
        collapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.apply(.idle) }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Is this CoreGraphics-global point on the panel? Used to tell a click on the
    /// pill apart from a click on the thing you want the text to land in.
    func contains(globalPoint: CGPoint) -> Bool {
        guard let panel, panel.isVisible, !panel.ignoresMouseEvents,
              let primary = NSScreen.screens.first else { return false }
        let flipped = NSPoint(x: globalPoint.x, y: primary.frame.maxY - globalPoint.y)
        return panel.frame.insetBy(dx: -6, dy: -6).contains(flipped)
    }

    // MARK: Geometry

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }

        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: compactSize),
                            styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered,
                            defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = content
        self.panel = panel

        // Follow the user to whatever desktop they switch to, rather than being
        // present on all of them at once. Joining every Space is what made it
        // visible on both sides of a four-finger swipe — it looked like a tail
        // stretched between desktops, and like the panel had never gone away.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                self?.handleSpaceChange()
            }
        return panel
    }

    /// Where the panel lives: an edge, plus how far down that edge.
    ///
    /// Docking to an edge rather than storing a free position is what stops it
    /// floating in the middle of the screen — and it fixes the expansion, which
    /// used to always grow leftwards regardless of where the pill was, sweeping a
    /// wide panel across whatever was underneath.
    enum Edge: String { case left, right }

    private static let edgeKey = "hudEdge"
    private static let offsetKey = "hudEdgeOffset"

    private var dockEdge: Edge {
        get { Edge(rawValue: UserDefaults.standard.string(forKey: Self.edgeKey) ?? "") ?? .right }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.edgeKey) }
    }

    /// Vertical centre of the panel, as a fraction of the screen's height.
    private var dockOffset: CGFloat {
        get {
            let stored = UserDefaults.standard.object(forKey: Self.offsetKey) as? Double
            return CGFloat(stored ?? 0.82)      // low, but clear of the dock
        }
        set { UserDefaults.standard.set(Double(newValue), forKey: Self.offsetKey) }
    }

    private var homeScreen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSPoint(x: lastCentreX, y: lastCentreY)) }
            ?? NSScreen.main ?? NSScreen.screens.first
    }
    private var lastCentreX: CGFloat = 0
    private var lastCentreY: CGFloat = 0

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: Self.edgeKey)
        UserDefaults.standard.removeObject(forKey: Self.offsetKey)
        UserDefaults.standard.removeObject(forKey: "hudAnchor")
        apply(state, animated: true)
    }

    /// Called when a drag finishes: pick the nearer edge and remember the height.
    func snapToEdge(from frame: NSRect) {
        let centre = NSPoint(x: frame.midX, y: frame.midY)
        lastCentreX = centre.x
        lastCentreY = centre.y
        let screen = NSScreen.screens.first { $0.frame.contains(centre) }
            ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }

        dockEdge = (centre.x - visible.minX) < (visible.maxX - centre.x) ? .left : .right
        let fraction = (visible.maxY - centre.y) / max(visible.height, 1)
        dockOffset = min(max(fraction, 0.04), 0.96)
        apply(state, animated: true)
    }

    private func frame(compact: Bool) -> NSRect {
        let size = compact ? compactSize : expandedSize
        // With the planet style, words appear where the planet was: bottom
        // centre, just above the Dock.
        if !compact, PopupStyle.current == .planet,
           let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            return OrbitModel.frame(in: visible, size: size, position: PlanetPosition.current)
        }
        guard let visible = homeScreen?.visibleFrame else {
            return NSRect(origin: .zero, size: size)
        }

        // The docked edge stays pinned; the panel only ever grows inward. That is
        // what keeps expanding from sweeping across the screen.
        let x = dockEdge == .left
            ? visible.minX + margin
            : visible.maxX - size.width - margin

        let centreY = visible.maxY - dockOffset * visible.height
        var rect = NSRect(x: x, y: centreY - size.height / 2, width: size.width, height: size.height)
        rect.origin.y = min(max(rect.origin.y, visible.minY + 6), visible.maxY - size.height - 6)

        lastCentreX = rect.midX
        lastCentreY = rect.midY
        if ProcessInfo.processInfo.environment["H2T_TRACE_FRAME"] != nil {
            Log.write("  frame compact=\(compact) rect=\(NSStringFromRect(rect)) visible=\(NSStringFromRect(visible))")
        }
        return rect
    }

    /// Keeps a frame wholly inside one display — used while dragging.
    static func confine(_ rect: NSRect) -> NSRect {
        let centre = NSPoint(x: rect.midX, y: rect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(centre) }
            ?? NSScreen.screens.min { a, b in
                distance(from: centre, to: a.frame) < distance(from: centre, to: b.frame)
            }
        guard let visible = screen?.visibleFrame else { return rect }
        var out = rect
        out.origin.x = min(max(out.origin.x, visible.minX + 4), visible.maxX - out.width - 4)
        out.origin.y = min(max(out.origin.y, visible.minY + 4), visible.maxY - out.height - 4)
        return out
    }

    private static func distance(from point: NSPoint, to rect: NSRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}

// MARK: -

private final class HUDView: NSView {

    var onClick: () -> Void = {}
    var onMoved: (NSRect) -> Void = { _ in }

    private var material: NSView?
    private let materialContent = NSView()
    private let compact = NSView()
    private let expanded = NSView()

    private let glyph = NSImageView()

    private let dot = NSView()
    private let elapsedLabel = NSTextField(labelWithString: "0:00")
    private let waveform = WaveformView()
    private let targetLabel = NSTextField(labelWithString: "")
    private let targetIcon = NSImageView()
    private let transcriptLabel = NSTextField(labelWithString: "")
    private var transcript = HUDTranscript()
    var listeningHint = "Listening… stop to see the transcript"
    private var waveformWidth: NSLayoutConstraint?

    private var hovering = false
    private var isIdle = true
    private var needsPermission = false

    /// What this view should settle at once any transition finishes. Deliberately
    /// faint while idle: the pill sits on screen all day and should read as
    /// something you can ignore, not something asking for attention.
    var restingAlpha: CGFloat {
        guard isIdle else { return 1 }
        if needsPermission { return hovering ? 1.0 : 0.85 }
        return hovering ? 0.9 : 0.20
    }
    private var dragOrigin: NSPoint?
    private var didDrag = false


    init() {
        super.init(frame: .zero)
        wantsLayer = true
        build()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(updateMaterialTransparency),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(updateMaterialTransparency),
            name: PanelBackground.didChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Build

    private func build() {
        // One native material surface, not several stacked faux-glass layers.
        // The active HUD is click-through, so it deliberately has no interactive
        // glass treatment. NSGlassEffectView is the AppKit glassEffect equivalent.
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            // Clear glass reveals more of the app underneath without fading
            // the transcript itself or weakening the system accessibility treatment.
            glass.style = .clear
            glass.cornerRadius = 19
            glass.contentView = NSView()
            material = glass
            pin(glass, to: self)
        } else {
            let frost = NSVisualEffectView()
            frost.material = .hudWindow
            frost.blendingMode = .behindWindow
            frost.state = .active
            frost.wantsLayer = true
            frost.layer?.cornerCurve = .continuous
            frost.layer?.masksToBounds = true
            material = frost
            pin(frost, to: self)
        }
        // Keep content above, not inside, the attenuated material: reducing a
        // parent glass view's alpha would also wash out every transcript glyph.
        pin(materialContent, to: self)
        updateMaterialTransparency()

        // — compact —
        var config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        config = config.applying(.init(paletteColors: [.labelColor]))
        glyph.image = NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "H2T")?
            .withSymbolConfiguration(config)
        glyph.translatesAutoresizingMaskIntoConstraints = false
        compact.addSubview(glyph)
        pin(compact, to: materialContent)
        NSLayoutConstraint.activate([
            glyph.centerXAnchor.constraint(equalTo: compact.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: compact.centerYAnchor),
        ])

        // — expanded —
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false

        elapsedLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        elapsedLabel.textColor = .secondaryLabelColor
        elapsedLabel.translatesAutoresizingMaskIntoConstraints = false

        waveform.translatesAutoresizingMaskIntoConstraints = false

        targetLabel.font = .systemFont(ofSize: 11, weight: .medium)
        targetLabel.textColor = .secondaryLabelColor
        targetLabel.alignment = .right
        targetLabel.lineBreakMode = .byTruncatingTail
        targetLabel.translatesAutoresizingMaskIntoConstraints = false

        targetIcon.imageScaling = .scaleProportionallyDown
        targetIcon.translatesAutoresizingMaskIntoConstraints = false

        transcriptLabel.font = .systemFont(ofSize: 14, weight: .regular)
        transcriptLabel.textColor = .labelColor
        transcriptLabel.maximumNumberOfLines = 3
        transcriptLabel.lineBreakMode = .byTruncatingTail
        transcriptLabel.usesSingleLineMode = false
        transcriptLabel.wantsLayer = true
        transcriptLabel.translatesAutoresizingMaskIntoConstraints = false

        // Labels must yield, always. A long transcript that resists compression
        // makes AppKit widen the window itself, which walked the panel off-screen.
        for label in [transcriptLabel, targetLabel, elapsedLabel] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }

        [dot, elapsedLabel, waveform, targetIcon, targetLabel, transcriptLabel].forEach(expanded.addSubview)
        pin(expanded, to: materialContent)

        let waveformWidth = waveform.widthAnchor.constraint(equalToConstant: 130)
        self.waveformWidth = waveformWidth
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
            dot.leadingAnchor.constraint(equalTo: expanded.leadingAnchor, constant: 16),
            dot.topAnchor.constraint(equalTo: expanded.topAnchor, constant: 15),

            elapsedLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            elapsedLabel.centerYAnchor.constraint(equalTo: dot.centerYAnchor),

            waveform.leadingAnchor.constraint(equalTo: elapsedLabel.trailingAnchor, constant: 12),
            waveform.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
            waveform.heightAnchor.constraint(equalToConstant: 14),
            waveform.trailingAnchor.constraint(lessThanOrEqualTo: targetIcon.leadingAnchor, constant: -12),
            waveformWidth,

            targetLabel.trailingAnchor.constraint(equalTo: expanded.trailingAnchor, constant: -16),
            targetLabel.centerYAnchor.constraint(equalTo: dot.centerYAnchor),

            targetIcon.trailingAnchor.constraint(equalTo: targetLabel.leadingAnchor, constant: -6),
            targetIcon.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
            targetIcon.widthAnchor.constraint(equalToConstant: 14),
            targetIcon.heightAnchor.constraint(equalToConstant: 14),

            transcriptLabel.leadingAnchor.constraint(equalTo: expanded.leadingAnchor, constant: 16),
            transcriptLabel.trailingAnchor.constraint(equalTo: expanded.trailingAnchor, constant: -16),
            transcriptLabel.bottomAnchor.constraint(equalTo: expanded.bottomAnchor, constant: -14),
            transcriptLabel.topAnchor.constraint(equalTo: dot.bottomAnchor, constant: 10),
        ])

    }

    @objc private func updateMaterialTransparency() {
        let workspace = NSWorkspace.shared
        let strongerContrast = workspace.accessibilityDisplayShouldReduceTransparency
            || workspace.accessibilityDisplayShouldIncreaseContrast
        let background = strongerContrast ? .solid : PanelBackground.current
        material?.alphaValue = background.materialAlpha
        if #available(macOS 26.0, *), let glass = material as? NSGlassEffectView {
            glass.style = background == .clear ? .clear : .regular
        }
    }

    private func pin(_ view: NSView, to parent: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: parent.topAnchor),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
        ])
    }

    override func layout() {
        super.layout()
        let radius = isIdle ? min(bounds.width, bounds.height) / 2 : 19
        if #available(macOS 26.0, *), let glass = material as? NSGlassEffectView {
            glass.cornerRadius = radius
        } else { material?.layer?.cornerRadius = radius }
        transcriptLabel.preferredMaxLayoutWidth = transcriptLabel.bounds.width
    }

    // MARK: State

    func apply(state: HUD.State) {
        switch state {
        case .idle:
            transcript.reset()
            transcriptLabel.stringValue = ""
            isIdle = true
            compact.isHidden = false
            expanded.isHidden = true
            stopPulse()
            waveform.reset()
            if needsPermission {
                glyph.contentTintColor = .systemOrange
                toolTip = "H2T needs Accessibility to use the keyboard trigger — click to fix"
            } else {
                glyph.contentTintColor = .labelColor
                toolTip = "Tap the trigger key to dictate · drag to an edge"
            }

        case .listening:
            enterExpanded()
            dot.layer?.backgroundColor = NSColor.systemRed.cgColor
            startPulse()
            elapsedLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            elapsedLabel.stringValue = "0:00"
            elapsedLabel.isHidden = false
            waveform.isHidden = false
            waveformWidth?.constant = 130
            transcript.listen(hint: listeningHint)
            transcriptLabel.stringValue = transcript.text
            transcriptLabel.textColor = .secondaryLabelColor

        case .processing(let label):
            enterExpanded()
            dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            stopPulse()
            waveform.isHidden = true
            waveformWidth?.constant = 0
            elapsedLabel.font = .systemFont(ofSize: 11, weight: .semibold)
            elapsedLabel.stringValue = label
            elapsedLabel.isHidden = false
            transcript.process()
            transcriptLabel.stringValue = transcript.text

        case .delivered(let app), .deliveredRaw(let app):
            enterExpanded()
            dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            stopPulse()
            waveform.isHidden = true
            waveformWidth?.constant = 0
            elapsedLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
            elapsedLabel.stringValue = "Inserted"
            if case .deliveredRaw = state {
                elapsedLabel.stringValue = "Inserted raw · cleanup unavailable"
                dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            }
            elapsedLabel.isHidden = false
            targetLabel.stringValue = app ?? ""
            targetIcon.isHidden = (targetIcon.image == nil)

        case .notice(let message):
            transcript.reset()
            enterExpanded()
            dot.layer?.backgroundColor = NSColor.systemYellow.cgColor
            stopPulse()
            waveform.isHidden = true
            waveformWidth?.constant = 0
            elapsedLabel.isHidden = true
            targetLabel.stringValue = ""
            targetIcon.isHidden = true
            transcriptLabel.textColor = .labelColor
            transcriptLabel.stringValue = message
        }
        needsLayout = true
    }

    private func enterExpanded() {
        isIdle = false
        compact.isHidden = true
        expanded.isHidden = false
        alphaValue = 1
        toolTip = nil
    }

    func setNeedsPermission(_ needed: Bool) { needsPermission = needed }

    func setTranscript(_ text: String) {
        if ProcessInfo.processInfo.environment["H2T_TRACE_FRAME"] != nil {
            Log.write("  setTranscript chars=\(text.count) idle=\(isIdle) "
                + "labelBounds=\(NSStringFromRect(transcriptLabel.bounds))")
        }
        guard !isIdle else { return }
        transcript.receive(text)
        transcriptLabel.textColor = .labelColor
        transcriptLabel.stringValue = text
    }

    func setLevel(_ level: Float) { waveform.push(level) }

    func setElapsed(_ seconds: TimeInterval) {
        guard !isIdle else { return }
        let whole = Int(seconds)
        elapsedLabel.stringValue = String(format: "%d:%02d", whole / 60, whole % 60)
    }

    func setTarget(_ app: String?, icon: NSImage?) {
        guard !isIdle else { return }
        targetLabel.stringValue = app ?? ""
        targetIcon.image = icon
        targetIcon.isHidden = (icon == nil)
    }

    private func startPulse() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        guard dot.layer?.animation(forKey: "pulse") == nil else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1.0
        animation.toValue = 0.2
        animation.duration = 0.72
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.layer?.add(animation, forKey: "pulse")
    }

    private func stopPulse() {
        dot.layer?.removeAnimation(forKey: "pulse")
    }

    // MARK: Interaction

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        if isIdle { animator().alphaValue = restingAlpha }
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        if isIdle { animator().alphaValue = restingAlpha }
    }

    override func mouseDown(with event: NSEvent) {
        didDrag = false
        dragOrigin = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin, let window else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - origin.x
        let dy = now.y - origin.y
        if !didDrag && (abs(dx) + abs(dy)) < 3 { return }
        didDrag = true

        var frame = window.frame
        frame.origin = NSPoint(x: frame.origin.x + dx, y: frame.origin.y + dy)
        window.setFrame(HUD.confine(frame), display: true)
        dragOrigin = now
    }

    override func mouseUp(with event: NSEvent) {
        dragOrigin = nil
        if didDrag {
            onMoved(window?.frame ?? .zero)
        } else {
            onClick()
        }
        didDrag = false
    }
}

// MARK: -

/// A rolling, mirrored level meter. Smoothed so speech reads as a shape rather
/// than a flicker.
private final class WaveformView: NSView {

    private var samples = [CGFloat](repeating: 0, count: 34)
    private var smoothed: CGFloat = 0

    func push(_ level: Float) {
        let value = max(0, min(1, CGFloat(level)))
        smoothed = smoothed * 0.62 + value * 0.38
        samples.removeFirst()
        samples.append(smoothed)
        needsDisplay = true
    }

    func reset() {
        samples = [CGFloat](repeating: 0, count: samples.count)
        smoothed = 0
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let barWidth: CGFloat = 2.5
        let spacing = (bounds.width - CGFloat(samples.count) * barWidth) / CGFloat(samples.count - 1)
        let midY = bounds.midY

        for (index, sample) in samples.enumerated() {
            // Newest on the right; older samples recede rather than vanish.
            let recency = CGFloat(index) / CGFloat(samples.count - 1)
            let alpha = 0.14 + 0.66 * recency
            NSColor.labelColor.withAlphaComponent(alpha).setFill()

            let height = max(barWidth, bounds.height * (0.10 + 0.90 * sample))
            let rect = NSRect(x: CGFloat(index) * (barWidth + spacing),
                              y: midY - height / 2,
                              width: barWidth,
                              height: height)
            NSBezierPath(roundedRect: rect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
        }
    }
}

/// How much of the app underneath shows through the dictation panel.
enum PanelBackground: String, CaseIterable {
    case clear, balanced, solid

    static let key = "panelBackground"
    static let didChange = Notification.Name("H2TPanelBackgroundDidChange")

    static var current: PanelBackground {
        PanelBackground(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .balanced
    }

    var title: String {
        switch self {
        case .clear:    return "Clear · most see-through"
        case .balanced: return "Balanced · easier to read"
        case .solid:    return "Solid · not see-through"
        }
    }

    var materialAlpha: CGFloat {
        switch self {
        case .clear:    return 0.45
        case .balanced: return 0.85
        case .solid:    return 1
        }
    }
}
