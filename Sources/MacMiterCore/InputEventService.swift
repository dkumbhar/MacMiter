import Foundation

/// Observes modifier-key state. Implemented by `SystemModifierMonitor`; faked in tests.
public protocol ModifierMonitorBackend: Sendable {
    func start(_ handler: @escaping @Sendable (ModifierSet) -> Void)
    func stop()
    func currentModifiers() -> ModifierSet
}

/// The single owner of the modifier-key listener. The monitor runs only while at least one client has
/// called `beginMonitoring()` (e.g. while a switcher session is open), so no listener lingers when idle.
public actor InputEventService {
    private let backend: ModifierMonitorBackend
    private let broadcaster = EventBroadcaster<ModifierSet>()
    private var clients = 0
    private let last = LastValue()

    private final class LastValue: @unchecked Sendable {
        private let lock = NSLock()
        private var value: ModifierSet?
        /// Returns true when `new` differs from the previous value.
        func update(_ new: ModifierSet?) -> Bool {
            lock.withLock {
                defer { value = new }
                return new != nil && value != new
            }
        }
    }

    public init(backend: ModifierMonitorBackend) {
        self.backend = backend
    }

    public func beginMonitoring() {
        clients += 1
        guard clients == 1 else { return }
        let broadcaster = broadcaster
        let last = last
        _ = last.update(backend.currentModifiers())
        backend.start { modifiers in
            if last.update(modifiers) { broadcaster.send(modifiers) }
        }
    }

    public func endMonitoring() {
        guard clients > 0 else { return }
        clients -= 1
        if clients == 0 { stopBackend() }
    }

    /// Distinct modifier-state changes while monitoring.
    public func modifiers() -> AsyncStream<ModifierSet> { broadcaster.stream() }

    public func currentModifiers() -> ModifierSet { backend.currentModifiers() }

    public func shutdown() {
        guard clients > 0 else { return }
        clients = 0
        stopBackend()
    }

    private func stopBackend() {
        backend.stop()
        _ = last.update(nil)
    }
}
