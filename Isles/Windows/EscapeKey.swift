import Carbon.HIToolbox

/// Escucha Esc sin tener el foco. Un atajo de Carbon no necesita el permiso de Accesibilidad.
final class EscapeKey {
    var action: () -> Void = {}
    var isEnabled = false {
        didSet { if isEnabled != oldValue { update() } }
    }

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    private func update() {
        guard isEnabled else {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = nil
            return
        }
        installHandler()
        let id = EventHotKeyID(signature: 0x49534C45, id: 1) // "ISLE"
        RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetEventDispatcherTarget(), 0, &hotKey)
    }

    private func installHandler() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let address = UInt(bitPattern: context)
            MainActor.assumeIsolated {
                Unmanaged<EscapeKey>.fromOpaque(UnsafeRawPointer(bitPattern: address)!).takeUnretainedValue().action()
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
