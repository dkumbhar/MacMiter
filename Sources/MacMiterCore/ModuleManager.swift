import Foundation

/// A feature module that owns system hooks (event taps, observers, listeners) while running.
/// `start()` is only called when stopped; `stop()` must release every hook.
public protocol AppModule: Sendable {
    var id: FeatureID { get }
    func start() async throws
    func stop() async
}

public enum ModuleState: Equatable, Sendable {
    /// No implementation is registered for this feature yet.
    case unavailable
    case stopped
    case running
    /// Enabled by the user but a required OS permission is missing. Nothing is running.
    case waitingForPermission(PermissionKind)
    case failed(reason: String)
}

/// Single owner of module lifecycle. Persists the user's enable/disable intent, gates modules on OS
/// permissions, and guarantees a module is never started twice or left running after being disabled
/// or after its permission is revoked.
public actor ModuleManager {
    private let modules: [FeatureID: any AppModule]
    private let store: any SettingsStore
    private let permissions: PermissionService
    private var settings: AppSettings = .defaults
    private var states: [FeatureID: ModuleState] = [:]
    private let broadcaster = EventBroadcaster<Void>()
    private var watchTask: Task<Void, Never>?
    private var reconciling = false
    private var needsAnotherPass = false
    /// True between system sleep and wake: no module may run, whatever the user's settings say.
    private var suspended = false

    public init(modules: [any AppModule], store: any SettingsStore, permissions: PermissionService) {
        self.modules = Dictionary(modules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.store = store
        self.permissions = permissions
        for id in FeatureID.allCases { states[id] = .unavailable }
    }

    /// Loads settings, starts every enabled module whose permissions are granted, and begins reacting to
    /// permission changes.
    public func bootstrap() async {
        do {
            settings = try store.load()
        } catch {
            AppLog.settings.error("Failed to load settings; using defaults")
            settings = .defaults
        }
        for id in FeatureID.allCases { states[id] = modules[id] == nil ? .unavailable : .stopped }
        await watchPermissions()
        await reconcile()
    }

    /// Emits after every state change so UI can re-read state. No payload on purpose.
    public func updates() -> AsyncStream<Void> { broadcaster.stream() }

    public func state(for id: FeatureID) -> ModuleState { states[id] ?? .unavailable }

    public func isEnabled(_ id: FeatureID) -> Bool { settings.enabledModules.contains(id) }

    /// Applies the change first, then persists. A persistence failure is thrown, but the running state
    /// still reflects what the user asked for.
    public func setEnabled(_ id: FeatureID, _ enabled: Bool) async throws {
        if enabled {
            settings.enabledModules.insert(id)
            // An explicit user action is the only thing that retries a failed module.
            if case .failed = states[id] { states[id] = .stopped }
        } else {
            settings.enabledModules.remove(id)
        }
        await reconcile()
        try store.save(settings)
    }

    public var isSuspended: Bool { suspended }

    /// Stops every running module (system going to sleep). The user's enable/disable intent is untouched,
    /// and nothing starts until `resume()`. Idempotent.
    public func suspend() async {
        guard !suspended else { return }
        suspended = true
        await reconcile()
    }

    /// Starts every module that is enabled and permitted again (system woke). A module that was running
    /// before sleep was fully stopped by `suspend()`, so it starts exactly once. Idempotent.
    public func resume() async {
        guard suspended else { return }
        suspended = false
        await reconcile()
    }

    /// Stops every running module and permission watching (app quit).
    public func shutdown() async {
        watchTask?.cancel()
        watchTask = nil
        for id in FeatureID.allCases where states[id] == .running {
            await stop(id)
            states[id] = .stopped
        }
        broadcaster.send(())
    }

    // MARK: - Reconciliation

    private func watchPermissions() async {
        guard watchTask == nil else { return }
        // Subscribe before the first reconcile so a change in between is not missed.
        let events = await permissions.events()
        watchTask = Task { [weak self] in
            for await _ in events {
                guard let self else { return }
                await self.reconcile()
            }
        }
    }

    /// Drives every module toward the desired state. Serialized so overlapping triggers (a toggle and a
    /// permission change at the same moment) can never double-start a module.
    private func reconcile() async {
        if reconciling {
            needsAnotherPass = true
            return
        }
        reconciling = true
        repeat {
            needsAnotherPass = false
            for id in FeatureID.allCases { await reconcileOne(id) }
            broadcaster.send(())
        } while needsAnotherPass
        reconciling = false
    }

    private func reconcileOne(_ id: FeatureID) async {
        guard modules[id] != nil else {
            states[id] = .unavailable
            return
        }
        if suspended {
            if states[id] == .running {
                await stop(id)
                states[id] = .stopped
            }
            return
        }
        guard settings.enabledModules.contains(id) else {
            if states[id] == .running { await stop(id) }
            states[id] = .stopped
            return
        }
        if case .failed = states[id] { return } // never retry automatically
        if let missing = await firstMissingPermission(for: id) {
            if states[id] == .running { await stop(id) }
            states[id] = .waitingForPermission(missing)
            return
        }
        if states[id] != .running { await start(id) }
    }

    private func firstMissingPermission(for id: FeatureID) async -> PermissionKind? {
        for kind in FeatureRequirements.permissions(for: id) where await permissions.status(for: kind) != .granted {
            return kind
        }
        return nil
    }

    private func start(_ id: FeatureID) async {
        guard let module = modules[id] else { return }
        do {
            try await module.start()
            states[id] = .running
            AppLog.modules.info("Module started: \(id.rawValue, privacy: .public)")
        } catch {
            // Make sure a half-started module leaves no hook behind.
            await module.stop()
            states[id] = .failed(reason: String(describing: type(of: error)))
            AppLog.modules.error("Module failed to start: \(id.rawValue, privacy: .public)")
        }
    }

    private func stop(_ id: FeatureID) async {
        guard let module = modules[id] else { return }
        await module.stop()
        AppLog.modules.info("Module stopped: \(id.rawValue, privacy: .public)")
    }
}
