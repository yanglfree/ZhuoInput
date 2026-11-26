import AppKit
import Carbon.HIToolbox

/// Owns a Carbon global hotkey. Carbon hotkeys need no Accessibility permission and work
/// while another app is focused, which is exactly what a WeChat-style screenshot shortcut needs.
@MainActor
public final class ScreenshotHotKey {
    private let id: UInt32
    private let ref: EventHotKeyRef
    private var isRegistered = true

    private static var nextID: UInt32 = 1
    private static var handlers: [UInt32: @MainActor () -> Void] = [:]
    private static var handlerInstalled = false

    private init(id: UInt32, ref: EventHotKeyRef) {
        self.id = id
        self.ref = ref
    }

    /// Returns `nil` when the system rejects the shortcut (most commonly because another
    /// app already registered the exact same chord).
    public static func register(
        _ shortcut: ScreenshotShortcut,
        handler: @escaping @MainActor () -> Void
    ) -> ScreenshotHotKey? {
        guard shortcut.isValid else { return nil }
        installHandlerIfNeeded()

        let id = nextID
        nextID += 1
        let hotKeyID = EventHotKeyID(signature: fourCharCode("ZHSC"), id: id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else { return nil }

        handlers[id] = handler
        return ScreenshotHotKey(id: id, ref: ref)
    }

    public func unregister() {
        guard isRegistered else { return }
        UnregisterEventHotKey(ref)
        Self.handlers[id] = nil
        isRegistered = false
    }

    fileprivate static func dispatch(id: UInt32) {
        handlers[id]?()
    }

    private static func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            zhuoScreenshotHotKeyHandler,
            1,
            &eventType,
            nil,
            nil
        )
        handlerInstalled = true
    }
}

private func fourCharCode(_ string: String) -> OSType {
    string.utf8.reduce(0) { ($0 << 8) + OSType($1) }
}

private func zhuoScreenshotHotKeyHandler(
    _ callRef: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }

    // Application-target Carbon event handlers are dispatched on the main run loop.
    MainActor.assumeIsolated {
        ScreenshotHotKey.dispatch(id: hotKeyID.id)
    }
    return noErr
}
