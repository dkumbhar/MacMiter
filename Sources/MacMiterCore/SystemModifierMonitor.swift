import AppKit
import Foundation

/// Observes modifier changes with `NSEvent` monitors (public API). The global monitor needs the
/// Accessibility permission the app already requests; the local one covers our own windows.
public final class SystemModifierMonitor: ModifierMonitorBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var monitors: [Any] = []
    private var generation = 0

    public init() {}

    public func start(_ handler: @escaping @Sendable (ModifierSet) -> Void) {
        let wanted = lock.withLock { () -> Int in generation += 1; return generation }
        // NSEvent monitors are installed on the main thread; FIFO order keeps start/stop consistent.
        DispatchQueue.main.async { [self] in
            guard lock.withLock({ generation }) == wanted else { return }
            let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
                handler(Self.modifiers(from: event.modifierFlags))
            }
            let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                handler(Self.modifiers(from: event.modifierFlags))
                return event
            }
            lock.withLock { monitors = [global, local].compactMap { $0 } }
        }
    }

    public func stop() {
        lock.withLock { generation += 1 }
        DispatchQueue.main.async { [self] in
            let removed = lock.withLock { () -> [Any] in
                defer { monitors = [] }
                return monitors
            }
            for monitor in removed { NSEvent.removeMonitor(monitor) }
        }
    }

    public func currentModifiers() -> ModifierSet { Self.modifiers(from: NSEvent.modifierFlags) }

    static func modifiers(from flags: NSEvent.ModifierFlags) -> ModifierSet {
        var set: ModifierSet = []
        if flags.contains(.command) { set.insert(.command) }
        if flags.contains(.option) { set.insert(.option) }
        if flags.contains(.control) { set.insert(.control) }
        if flags.contains(.shift) { set.insert(.shift) }
        return set
    }
}
