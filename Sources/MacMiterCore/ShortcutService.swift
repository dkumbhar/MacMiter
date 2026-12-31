import Foundation

/// Registers global hotkeys with the OS. Implemented by `CarbonHotKeyBackend`; faked in tests.
public protocol HotKeyBackend: Sendable {
    /// Returns false when the OS refuses the chord (typically because another app owns it).
    func register(_ chord: KeyChord, token: UInt32) -> Bool
    func unregister(token: UInt32)
    func setPressHandler(_ handler: @escaping @Sendable (UInt32) -> Void)
}

public enum ShortcutRegistrationResult: Equatable, Sendable {
    case registered
    case conflict(with: BindingID)
    /// A chord that belongs to macOS or to every app's menus (⌘Q, ⌘Tab, ⌘Space, ...).
    case reserved
    /// No ⌘/⌥/⌃ modifier, so it would steal normal typing.
    case invalid
    case systemRejected
}

/// The single owner of global hotkeys (AGENTS.md: one owner per hotkey). Modules ask it to register
/// bindings by `BindingID` and subscribe to `events()`.
public actor ShortcutService {
    private struct Entry { var chord: KeyChord; var token: UInt32 }

    /// Lock-protected so the OS callback thread can resolve tokens synchronously and in order.
    private final class Delivery: @unchecked Sendable {
        private let lock = NSLock()
        private var tokens: [UInt32: BindingID] = [:]
        let broadcaster = EventBroadcaster<BindingID>()
        func set(_ id: BindingID?, for token: UInt32) { lock.withLock { tokens[token] = id } }
        func deliver(_ token: UInt32) {
            if let id = lock.withLock({ tokens[token] }) { broadcaster.send(id) }
        }
    }

    public static let reservedChords: Set<KeyChord> = [
        KeyChord(keyCode: KeyCode.escape, modifiers: [.command, .option]), // Force Quit
        KeyChord(keyCode: KeyCode.q, modifiers: [.command, .control]),     // Lock Screen
        KeyChord(keyCode: KeyCode.space, modifiers: [.command, .control]), // Character Viewer
    ]

    private let backend: HotKeyBackend
    private let delivery = Delivery()
    private var entries: [BindingID: Entry] = [:]
    private var nextToken: UInt32 = 1

    public init(backend: HotKeyBackend) {
        self.backend = backend
        let delivery = delivery
        backend.setPressHandler { token in delivery.deliver(token) }
    }

    /// Validates a chord according to global shortcut rules and checks for conflicts with registered hotkeys.
    public func validate(_ chord: KeyChord, for id: BindingID, allowBareKey: Bool = false) -> ShortcutRegistrationResult {
        if !allowBareKey {
            let actionModifiers: ModifierSet = [.command, .option, .control]
            if chord.modifiers.isDisjoint(with: actionModifiers) { return .invalid }
            // ⌘ or ⌘⇧ with a plain key is an app-menu shortcut (⌘Q, ⌘Tab, ⌘Space, ⌘⇧4, ...).
            if chord.modifiers.isDisjoint(with: [.option, .control]) { return .reserved }
            if Self.reservedChords.contains(chord) { return .reserved }
        }
        let old = entries[id]
        if old?.chord == chord { return .registered }
        if let owner = entries.first(where: { $0.key != id && $0.value.chord == chord })?.key {
            return .conflict(with: owner)
        }
        return .registered
    }

    /// - Parameter allowBareKey: session-only bindings such as Esc have no modifier by design.
    public func register(_ id: BindingID, chord: KeyChord, allowBareKey: Bool = false) -> ShortcutRegistrationResult {
        let validation = validate(chord, for: id, allowBareKey: allowBareKey)
        if validation != .registered { return validation }
        let old = entries[id]
        if old?.chord == chord { return .registered }
        // Register the new chord first so a failure leaves the previous one working.
        let token = nextToken
        nextToken += 1
        guard backend.register(chord, token: token) else { return .systemRejected }
        delivery.set(id, for: token)
        entries[id] = Entry(chord: chord, token: token)
        if let old {
            delivery.set(nil, for: old.token)
            backend.unregister(token: old.token)
        }
        return .registered
    }

    public func unregister(_ id: BindingID) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        delivery.set(nil, for: entry.token)
        backend.unregister(token: entry.token)
    }

    public func chord(for id: BindingID) -> KeyChord? { entries[id]?.chord }

    public func registeredBindings() -> [BindingID: KeyChord] { entries.mapValues(\.chord) }

    public func events() -> AsyncStream<BindingID> { delivery.broadcaster.stream() }

    public func shutdown() {
        for id in Array(entries.keys) { unregister(id) }
    }
}
