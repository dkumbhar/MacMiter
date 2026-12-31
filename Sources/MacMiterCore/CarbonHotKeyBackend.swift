import Carbon.HIToolbox
import Foundation

/// Public-API global hotkeys via Carbon `RegisterEventHotKey` (no event tap, so no Input Monitoring
/// permission is needed). All hotkeys are released on `deinit`.
public final class CarbonHotKeyBackend: HotKeyBackend, @unchecked Sendable {
    /// State shared with the C callback. Retained for the lifetime of the installed event handler.
    private final class Context: @unchecked Sendable {
        let signature: OSType
        private let lock = NSLock()
        private var handler: (@Sendable (UInt32) -> Void)?
        init(signature: OSType) { self.signature = signature }
        func setHandler(_ handler: @escaping @Sendable (UInt32) -> Void) { lock.withLock { self.handler = handler } }
        func fire(_ token: UInt32) { lock.withLock { handler }?(token) }
    }

    private static let counterLock = NSLock()
    nonisolated(unsafe) private static var nextSignature: OSType = 0x4D45_0000 // 'ME' + instance number

    private let context: Context
    private let lock = NSLock()
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlerRef: EventHandlerRef?

    public init() {
        let signature = Self.counterLock.withLock { () -> OSType in
            Self.nextSignature += 1
            return Self.nextSignature
        }
        context = Context(signature: signature)

        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let context = Unmanaged<Context>.fromOpaque(userData).takeUnretainedValue()
            // Every backend sees every hotkey event; only handle our own.
            guard hotKeyID.signature == context.signature else { return OSStatus(eventNotHandledErr) }
            context.fire(hotKeyID.id)
            return noErr
        }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var ref: EventHandlerRef?
        let userData = Unmanaged.passRetained(context).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec, userData, &ref)
        if status == noErr {
            handlerRef = ref
        } else {
            Unmanaged<Context>.fromOpaque(userData).release()
            AppLog.shortcuts.error("InstallEventHandler failed: \(status)")
        }
    }

    deinit {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            Unmanaged.passUnretained(context).release() // balances passRetained in init
        }
    }

    public func setPressHandler(_ handler: @escaping @Sendable (UInt32) -> Void) {
        context.setHandler(handler)
    }

    public func register(_ chord: KeyChord, token: UInt32) -> Bool {
        guard handlerRef != nil else { return false }
        let id = EventHotKeyID(signature: context.signature, id: token)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(chord.keyCode, Self.carbonModifiers(chord.modifiers), id,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            AppLog.shortcuts.info("RegisterEventHotKey refused chord \(chord.displayString, privacy: .public): \(status)")
            return false
        }
        // Re-registering a token must release the previous Carbon registration, or it stays live and leaks.
        if let previous = lock.withLock({ refs.updateValue(ref, forKey: token) }) { UnregisterEventHotKey(previous) }
        return true
    }

    public func unregister(token: UInt32) {
        if let ref = lock.withLock({ refs.removeValue(forKey: token) }) { UnregisterEventHotKey(ref) }
    }

    static func carbonModifiers(_ modifiers: ModifierSet) -> UInt32 {
        var flags: UInt32 = 0
        if modifiers.contains(.command) { flags |= UInt32(cmdKey) }
        if modifiers.contains(.option) { flags |= UInt32(optionKey) }
        if modifiers.contains(.control) { flags |= UInt32(controlKey) }
        if modifiers.contains(.shift) { flags |= UInt32(shiftKey) }
        return flags
    }
}
