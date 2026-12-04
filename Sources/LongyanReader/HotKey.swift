import Carbon.HIToolbox

/// A system-wide hotkey through Carbon. Needs no Accessibility permission itself.
final class HotKey {
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var installed = false
    private var ref: EventHotKeyRef?
    /// Whether macOS took the registration. It says yes even when another app has registered
    /// the same keys (measured on macOS 26: status 0 in a second process, with and without
    /// kEventHotKeyExclusive), so false means the registration itself failed.
    let registered: Bool

    init(keyCode: Int, modifiers: Int, id: UInt32, handler: @escaping () -> Void) {
        HotKey.handlers[id] = handler
        HotKey.installHandlerOnce()
        let hotKeyID = EventHotKeyID(signature: OSType(0x4C4E_5952), id: id)  // 'LNYR'
        var made: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID, GetApplicationEventTarget(), 0, &made)
        ref = made
        registered = status == noErr && made != nil
    }

    deinit { if let ref { UnregisterEventHotKey(ref) } }

    private static func installHandlerOnce() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            HotKey.handlers[id.id]?()
            return noErr
        }, 1, &spec, nil, nil)
    }
}
