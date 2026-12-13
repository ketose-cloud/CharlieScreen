import Carbon

/// Globale Tastenkombination (funktioniert in jeder App, ohne Bedienungshilfen-Freigabe).
/// Jede Instanz hat eine eigene ID; der Handler reagiert nur auf seine eigene Kombination.
final class HotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: () -> Void
    private let hotKeyID: UInt32
    private let name: String

    /// keyCode z. B. kVK_ANSI_R, modifiers z. B. cmdKey | optionKey.
    init(keyCode: Int, modifiers: Int, id: UInt32, name: String, action: @escaping () -> Void) {
        self.action = action
        self.hotKeyID = id
        self.name = name
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let hk = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            guard err == noErr, pressed.id == hk.hotKeyID else { return OSStatus(eventNotHandledErr) }
            hk.action()
            return noErr
        }, 1, &spec, me, &handlerRef)
        let hkID = EventHotKeyID(signature: OSType(0x4348_5253), id: id)   // „CHRS“
        let reg = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hkID, GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr || reg != noErr {
            Log.event("fehler", ["wo": "tastenkürzel", "text": "\(name) ging nicht (\(status)/\(reg)) – belegt von einer anderen App?"])
        }
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
