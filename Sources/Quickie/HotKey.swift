import Carbon.HIToolbox

/// A system-wide keyboard shortcut registered with Carbon's RegisterEventHotKey.
/// Unlike an event tap, it needs no permission and costs nothing between presses.
/// Call unregister before dropping it.
@MainActor
final class HotKey {
    /// Called with the time of the key press, in seconds since system startup (see GetCurrentEventTime).
    private let action: (EventTime) -> Void
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// `keyCode` is a virtual key code such as kVK_F11, `modifiers` Carbon flags such as cmdKey.
    init?(keyCode: Int, modifiers: Int, action: @escaping (EventTime) -> Void) {
        self.action = action

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                let time = GetEventTime(event)
                MainActor.assumeIsolated {
                    Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue().action(time)
                }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        guard handlerStatus == noErr else {
            Log.app.error("InstallEventHandler failed: \(handlerStatus)")
            return nil
        }

        let id = EventHotKeyID(signature: OSType(0x5149_434B), id: 1) // "QICK"
        let registerStatus = RegisterEventHotKey(
            UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &hotKeyRef
        )
        guard registerStatus == noErr else {
            Log.app.error("RegisterEventHotKey failed: \(registerStatus)")
            RemoveEventHandler(handlerRef)
            return nil
        }
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
        hotKeyRef = nil
        handlerRef = nil
    }
}
