import Foundation

/// Owns which of the active profile's chords are registered. A chord is registered only while the module
/// that owns it is running (`activate`/`deactivate`), so a disabled module leaves no hotkey behind.
/// Switching profiles releases the old chords before taking the new ones. Chords are validated and
/// deduplicated by `ShortcutService`; a refused chord is reported, never installed.
public actor ProfileService {
    public enum BindingState: Equatable, Sendable {
        case registered
        /// The owning module is off, so the chord is intentionally not registered.
        case featureOff
        /// Not installed: reserved, in use by another binding, or refused by the OS.
        case failed(ShortcutRegistrationResult)
    }

    public struct BindingStatus: Equatable, Sendable {
        public let binding: ProfileBinding
        public let state: BindingState
        public let isCustom: Bool
        public let defaultChord: KeyChord

        public init(
            binding: ProfileBinding,
            state: BindingState,
            isCustom: Bool = false,
            defaultChord: KeyChord? = nil
        ) {
            self.binding = binding
            self.state = state
            self.isCustom = isCustom
            self.defaultChord = defaultChord ?? binding.chord
        }
    }

    private let shortcuts: ShortcutService
    private let store: any ProfileStore
    private var config = ProfileConfig.defaults
    private var activeFeatures: Set<FeatureID> = []
    /// Chords this service has registered.
    private var owned: [BindingID: KeyChord] = [:]
    private var failures: [BindingID: ShortcutRegistrationResult] = [:]
    private let broadcaster = EventBroadcaster<Void>()
    private var needsAnotherPass = false
    /// The single reconciliation loop. Every caller awaits it, so a change is applied before the call returns.
    private var reconcileTask: Task<Void, Never>?

    public init(shortcuts: ShortcutService, store: any ProfileStore) {
        self.shortcuts = shortcuts
        self.store = store
    }

    public var activeProfile: ProfileID { config.activeProfile }

    /// Emits after every reconciliation so UI can re-read `statuses()`.
    public func updates() -> AsyncStream<Void> { broadcaster.stream() }

    /// Reads the saved choice. Call before any module starts.
    public func load() {
        do {
            config = try store.load()
        } catch {
            AppLog.settings.error("Failed to load profile; using the default profile")
            config = .defaults
        }
    }

    /// Applies the profile first, then persists it. A persistence failure is thrown, but the profile in use
    /// still is the one the user chose.
    public func setProfile(_ profile: ProfileID) async throws {
        config.activeProfile = profile
        await reconcile()
        try store.save(config)
    }

    public func activate(_ feature: FeatureID) async {
        activeFeatures.insert(feature)
        await reconcile()
    }

    public func deactivate(_ feature: FeatureID) async {
        activeFeatures.remove(feature)
        await reconcile()
    }

    /// Effective bindings for the active profile (or the specified profile) including any custom overrides.
    public func effectiveBindings(for profile: ProfileID? = nil) -> [ProfileBinding] {
        config.effectiveBindings(for: profile ?? config.activeProfile)
    }

    /// The switcher's next and previous chords are one shortcut: previous is next plus ⇧.
    static let switcherPair: Set<BindingID> = [.switcherNext, .switcherPrevious]

    /// The chords to store when the user records `chord` for `bindingID`. For the switcher, both halves of the
    /// pair; otherwise just the one. Nil when the recorded chord cannot form a valid pair.
    static func requestedChords(_ chord: KeyChord, for bindingID: BindingID) -> [BindingID: KeyChord]? {
        guard switcherPair.contains(bindingID) else { return [bindingID: chord] }
        // Releasing the held modifier finishes a switch, so one of ⌃ ⌥ ⌘ must be held. ⇧ only reverses.
        let held = chord.modifiers.subtracting(.shift)
        guard !held.isDisjoint(with: [.control, .option, .command]) else { return nil }
        return [
            .switcherNext: KeyChord(keyCode: chord.keyCode, modifiers: held),
            .switcherPrevious: KeyChord(keyCode: chord.keyCode, modifiers: held.union(.shift)),
        ]
    }

    /// Sets a custom chord override for a binding in the active profile.
    ///
    /// The override is applied by changing the configuration and letting reconciliation register it, so chord
    /// ownership is only ever changed in one place even when this overlaps a profile switch or module start.
    /// Recording either switcher chord sets both: previous is always next plus ⇧.
    public func setOverride(_ chord: KeyChord, for bindingID: BindingID) async throws -> ShortcutRegistrationResult {
        let profile = config.activeProfile
        guard let binding = config.effectiveBindings(for: profile).first(where: { $0.id == bindingID }) else {
            return .invalid
        }
        guard let requested = Self.requestedChords(chord, for: bindingID) else { return .invalid }

        // Validate basic rules and global conflicts for every chord being set.
        for (id, requestedChord) in requested.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let validation = await shortcuts.validate(requestedChord, for: id)
            if validation != .registered { return validation }
        }

        // State may have changed while validation was suspended. Re-check against what is current now.
        guard config.activeProfile == profile else { return .conflict(with: bindingID) }
        let others = config.effectiveBindings(for: profile).filter { requested[$0.id] == nil }
        for requestedChord in requested.values {
            if let conflict = others.first(where: { $0.chord == requestedChord }) { return .conflict(with: conflict.id) }
        }

        let previous = requested.keys.reduce(into: [BindingID: KeyChord?]()) { $0[$1] = config.overrides[profile]?[$1] }
        for (id, requestedChord) in requested { config.setOverride(requestedChord, for: id, in: profile) }
        await reconcile()

        // If the feature is running, every chord must actually be installed. Otherwise roll all of them back.
        if config.activeProfile == profile, activeFeatures.contains(binding.feature),
           let failedID = requested.keys.sorted(by: { $0.rawValue < $1.rawValue }).first(where: { owned[$0] != requested[$0] }) {
            let failure = failures[failedID] ?? .systemRejected
            for (id, old) in previous {
                if let old { config.setOverride(old, for: id, in: profile) } else { config.clearOverride(for: id, in: profile) }
            }
            await reconcile()
            return failure == .registered ? .systemRejected : failure
        }

        try store.save(config)
        return .registered
    }

    /// Clears a custom override for a binding, returning it to the profile default. Restoring either switcher
    /// chord restores both, so they stay a pair.
    public func clearOverride(for bindingID: BindingID) async throws {
        let ids = Self.switcherPair.contains(bindingID) ? Self.switcherPair : [bindingID]
        for id in ids { config.clearOverride(for: id, in: config.activeProfile) }
        await reconcile()
        try store.save(config)
    }

    /// Clears all custom overrides for the active profile.
    public func resetOverrides() async throws {
        config.resetOverrides(in: config.activeProfile)
        await reconcile()
        try store.save(config)
    }

    /// Every chord of the active profile with what became of it.
    public func statuses() -> [BindingStatus] {
        let defaults = ProfileCatalog.bindings(for: config.activeProfile)
        let defaultMap = Dictionary(defaults.map { ($0.id, $0.chord) }, uniquingKeysWith: { first, _ in first })
        let profileOverrides = config.overrides[config.activeProfile] ?? [:]
        let effective = config.effectiveBindings(for: config.activeProfile)

        return effective.map { binding in
            let state: BindingState
            if !activeFeatures.contains(binding.feature) {
                state = .featureOff
            } else if owned[binding.id] != nil {
                state = .registered
            } else {
                state = .failed(failures[binding.id] ?? .systemRejected)
            }
            let isCustom = profileOverrides[binding.id] != nil
            let defaultChord = defaultMap[binding.id] ?? binding.chord
            return BindingStatus(binding: binding, state: state, isCustom: isCustom, defaultChord: defaultChord)
        }
    }

    public func shutdown() async {
        activeFeatures = []
        await reconcile()
    }

    // MARK: - Reconciliation

    /// Serialized so overlapping triggers (a profile switch while a module starts) cannot interleave. A caller
    /// that arrives during a pass waits until a pass that includes its change has finished.
    private func reconcile() async {
        needsAnotherPass = true
        if let running = reconcileTask {
            await running.value
            return
        }
        let task = Task { await self.runReconcileLoop() }
        reconcileTask = task
        await task.value
    }

    private func runReconcileLoop() async {
        while needsAnotherPass {
            needsAnotherPass = false
            await applyDesiredBindings()
            broadcaster.send(())
        }
        reconcileTask = nil
    }

    private func applyDesiredBindings() async {
        let desired = Dictionary(
            config.effectiveBindings(for: config.activeProfile)
                .filter { activeFeatures.contains($0.feature) }
                .map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // Release first, so a chord that moves between bindings is free before it is taken again.
        for (id, chord) in Array(owned) where desired[id]?.chord != chord {
            await shortcuts.unregister(id)
            owned[id] = nil
        }
        failures = failures.filter { desired[$0.key] != nil }
        for binding in desired.values.sorted(by: { $0.id.rawValue < $1.id.rawValue }) where owned[binding.id] == nil {
            let result = await shortcuts.register(binding.id, chord: binding.chord)
            if result == .registered {
                owned[binding.id] = binding.chord
                failures[binding.id] = nil
            } else {
                failures[binding.id] = result
                AppLog.shortcuts.info("Shortcut not installed (\(binding.id.rawValue, privacy: .public))")
            }
        }
    }
}

/// Window switcher module: its chords exist only while it runs.
public actor SwitcherModule: AppModule {
    public nonisolated let id = FeatureID.windowSwitcher
    private let controller: SwitcherController
    private let profile: ProfileService

    public init(controller: SwitcherController, profile: ProfileService) {
        self.controller = controller
        self.profile = profile
    }

    public func start() async throws {
        await controller.start()
        await profile.activate(.windowSwitcher)
    }

    public func stop() async {
        await profile.deactivate(.windowSwitcher)
        await controller.stop()
    }
}

/// Snapping module: turns the profile's snap chords into actions on the frontmost window.
public actor SnappingModule: AppModule {
    private static let actions: [BindingID: WindowAction] = [
        .snapLeftHalf: .snap(.leftHalf), .snapRightHalf: .snap(.rightHalf),
        .snapTopHalf: .snap(.topHalf), .snapBottomHalf: .snap(.bottomHalf),
        .snapTopLeft: .snap(.topLeft), .snapTopRight: .snap(.topRight),
        .snapBottomLeft: .snap(.bottomLeft), .snapBottomRight: .snap(.bottomRight),
        .snapLeftThird: .snap(.leftThird), .snapCenterThird: .snap(.centerThird), .snapRightThird: .snap(.rightThird),
        .snapLeftTwoThirds: .snap(.leftTwoThirds), .snapRightTwoThirds: .snap(.rightTwoThirds),
        .snapNextDisplay: .moveToNextDisplay, .snapPreviousDisplay: .moveToPreviousDisplay,
        .snapCenter: .snap(.center), .snapAlmostMaximize: .snap(.almostMaximize),
        .snapMaximize: .snap(.maximize), .snapRestore: .restore,
    ]

    public nonisolated let id = FeatureID.snapping
    private let shortcuts: ShortcutService
    private let registry: WindowRegistry
    private let actions: any WindowActionServiceProtocol
    private let profile: ProfileService
    private let edgeSnapping: EdgeDragSnappingService?
    private var listenTask: Task<Void, Never>?
    private var running = false

    public init(
        shortcuts: ShortcutService,
        registry: WindowRegistry,
        actions: any WindowActionServiceProtocol,
        profile: ProfileService,
        edgeSnapping: EdgeDragSnappingService? = nil
    ) {
        self.shortcuts = shortcuts
        self.registry = registry
        self.actions = actions
        self.profile = profile
        self.edgeSnapping = edgeSnapping
    }

    public func start() async throws {
        guard !running else { return }
        running = true
        await registry.retain()
        let events = await shortcuts.events()
        listenTask = Task { [weak self] in
            for await id in events {
                guard !Task.isCancelled, let self else { return }
                await self.handle(id)
            }
        }
        await profile.activate(.snapping)
        try? await edgeSnapping?.start()
    }

    public func stop() async {
        guard running else { return }
        running = false
        listenTask?.cancel()
        listenTask = nil
        await edgeSnapping?.stop()
        await profile.deactivate(.snapping)
        await registry.release()
    }

    /// Applies `action` to the frontmost non-minimized window through `WindowActionService` (the sole window
    /// mutator). A no-op while the module is stopped, and when no eligible window exists. Used by the menu bar.
    @discardableResult
    public func performOnFrontmost(_ action: WindowAction) async -> WindowActionResult? {
        guard running else { return nil }
        // The registry lists windows most recently used first, so the first visible one is the frontmost.
        guard let target = await registry.snapshot().first(where: { !$0.isMinimized }) else {
            AppLog.windows.info("Snap ignored: no eligible window (\(String(describing: action), privacy: .public))")
            return nil
        }
        let result = await actions.perform(action, on: target.id)
        if result != .success {
            AppLog.windows.info("Snap action did not complete: \(String(describing: result), privacy: .public)")
        }
        return result
    }

    private func handle(_ id: BindingID) async {
        guard let action = Self.actions[id] else { return }
        await performOnFrontmost(action)
    }
}
