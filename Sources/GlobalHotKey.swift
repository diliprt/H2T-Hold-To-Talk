import Carbon

/// A system-wide shortcut — ⌃⌥V paste-last, the refine shortcut. A registered
/// hot key needs no extra permission, unlike an event tap.
final class GlobalHotKey {
    private static let signature = OSType(0x5146_4C56) // "QFLV"
    private static var handlerRef: EventHandlerRef?
    private static var actions: [UInt32: () -> Void] = [:]

    private let id: UInt32
    private var hotKeyRef: EventHotKeyRef?

    /// `id` tells hot keys apart: one handler serves them all.
    init(id: UInt32, action: @escaping () -> Void) {
        self.id = id
        Self.actions[id] = action
    }

    /// Replaces whatever this hot key had. Returns false if another app owns
    /// the combo or it can't be registered.
    @discardableResult
    func register(_ combo: KeyCombo) -> Bool {
        unregister()
        Self.installHandler()
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers.carbonFlags,
                                         hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        guard status == noErr else {
            hotKeyRef = nil
            return false
        }
        return true
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    private static func installHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            guard let event,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID) == noErr,
                  hotKeyID.signature == GlobalHotKey.signature,
                  let action = GlobalHotKey.actions[hotKeyID.id]
            else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { action() }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }
}
