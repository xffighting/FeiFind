import Carbon.HIToolbox

/// Registers just one shortcut. No keyboard monitoring or Accessibility access.
@MainActor final class GlobalKey {
    nonisolated static var identifier: EventHotKeyID { EventHotKeyID(signature: 0x46656946, id: 1) }
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var registered: Bool { ref != nil }
    private(set) var conflict = false
    var pressed: (() -> Void)?

    @discardableResult func register(alternate: Bool, isolated: Bool = false) -> Bool {
        stop()
        let target = GetApplicationEventTarget()
        let code = isolated ? kVK_F18 : kVK_Space
        let flags = isolated ? cmdKey | controlKey | optionKey | shiftKey : optionKey | (alternate ? controlKey : 0)
        let status = RegisterEventHotKey(UInt32(code), UInt32(flags), Self.identifier, target,
                                         UInt32(kEventHotKeyExclusive), &ref)
        conflict = status == eventHotKeyExistsErr
        guard status == noErr else { return false }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(target, { _, event, raw in
            var id = EventHotKeyID()
            guard let raw, let event,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == GlobalKey.identifier.signature, id.id == GlobalKey.identifier.id else {
                return OSStatus(eventNotHandledErr)
            }
            // The application event target delivers on the main thread.
            MainActor.assumeIsolated { Unmanaged<GlobalKey>.fromOpaque(raw).takeUnretainedValue().pressed?() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if result != noErr { stop(); return false }
        return true
    }

    func stop() {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
}
