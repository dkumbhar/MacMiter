import Foundation
import Testing
@testable import MacMiterCore

/// Controllable stand-in for the NSWorkspace sleep/wake notifications.
final class FakePowerProvider: PowerProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<PowerEvent>.Continuation] = [:]

    var activeSubscriptions: Int { lock.withLock { continuations.count } }

    func send(_ event: PowerEvent) {
        let targets = lock.withLock { Array(continuations.values) }
        for c in targets { c.yield(event) }
    }

    func events() -> AsyncStream<PowerEvent> {
        AsyncStream { continuation in
            let id = UUID()
            lock.withLock { continuations[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                self?.lock.withLock { self?.continuations[id] = nil }
            }
        }
    }
}

/// ModuleManager suspend/resume: the unit that makes sleep/wake safe for every module at once.
@Suite struct SleepWakeManagerTests {
    private func make(
        _ modules: [any AppModule], enabled: Set<FeatureID> = [.windowSwitcher, .snapping, .previews],
        permissions: PermissionService = allGrantedPermissions()
    ) async -> ModuleManager {
        let manager = ModuleManager(
            modules: modules, store: InMemorySettingsStore(AppSettings(enabledModules: enabled)), permissions: permissions
        )
        await manager.bootstrap()
        return manager
    }

    @Test func AC16_sleepReleasesEveryHookAndWakeRestoresExactlyOne() async {
        let module = FakeModule(id: .snapping)
        let manager = await make([module])
        #expect(await module.activeHooks == 1)

        await manager.suspend()
        #expect(await module.activeHooks == 0)
        #expect(await manager.state(for: .snapping) == .stopped)

        await manager.resume()
        #expect(await module.activeHooks == 1)
        #expect(await manager.state(for: .snapping) == .running)
        #expect(await module.startCalls == 2)
        #expect(await module.stopCalls == 1)
    }

    @Test func AC16_repeatedCyclesNeverDuplicateHooks() async {
        let module = FakeModule(id: .snapping)
        let manager = await make([module])
        for _ in 0..<5 {
            await manager.suspend()
            await manager.resume()
        }
        #expect(await module.activeHooks == 1)
        #expect(await module.startCalls == 6)
        #expect(await module.stopCalls == 5)
    }

    @Test func suspendAndResumeAreIdempotent() async {
        let module = FakeModule(id: .snapping)
        let manager = await make([module])
        await manager.resume() // wake without a prior sleep
        #expect(await module.startCalls == 1)

        await manager.suspend()
        await manager.suspend()
        #expect(await module.stopCalls == 1)

        await manager.resume()
        await manager.resume()
        #expect(await module.startCalls == 2)
        #expect(await module.activeHooks == 1)
    }

    @Test func disabledModuleStaysOffAcrossSleepAndWake() async {
        let module = FakeModule(id: .previews)
        let manager = await make([module], enabled: [])
        await manager.suspend()
        await manager.resume()
        #expect(await module.startCalls == 0)
        #expect(await manager.state(for: .previews) == .stopped)
    }

    @Test func enablingWhileAsleepStartsOnlyOnWake() async throws {
        let module = FakeModule(id: .snapping)
        let manager = await make([module], enabled: [])
        await manager.suspend()

        try await manager.setEnabled(.snapping, true)
        #expect(await module.startCalls == 0)
        #expect(await manager.isEnabled(.snapping))

        await manager.resume()
        #expect(await module.startCalls == 1)
        #expect(await module.activeHooks == 1)
    }

    @Test func permissionRevokedDuringSleepKeepsModuleOffOnWake() async {
        let checker = FakePermissionChecker(granted: [.accessibility])
        let module = FakeModule(id: .snapping)
        let manager = await make([module], permissions: PermissionService(checker: checker))
        await manager.suspend()
        checker.revoke(.accessibility)
        await manager.resume()
        #expect(await module.activeHooks == 0)
        #expect(await manager.state(for: .snapping) == .waitingForPermission(.accessibility))
    }

    @Test func failedModuleIsNotRetriedByWake() async {
        let module = FakeModule(id: .snapping, failOnStart: true)
        let manager = await make([module])
        await manager.suspend()
        await manager.resume()
        #expect(await module.startCalls == 1)
        guard case .failed = await manager.state(for: .snapping) else {
            Issue.record("expected .failed")
            return
        }
    }

    @Test func shutdownWhileAsleepIsClean() async {
        let module = FakeModule(id: .snapping)
        let manager = await make([module])
        await manager.suspend()
        await manager.shutdown()
        #expect(await module.activeHooks == 0)
    }
}

/// The coordinator that connects OS power notifications to the manager and the display registry.
@Suite struct SleepWakeCoordinatorTests {
    private func make() async -> (SleepWakeCoordinator, FakePowerProvider, FakeModule, ModuleManager) {
        let module = FakeModule(id: .snapping)
        let manager = ModuleManager(
            modules: [module], store: InMemorySettingsStore(.defaults), permissions: allGrantedPermissions()
        )
        await manager.bootstrap()
        let power = FakePowerProvider()
        let displays = DisplayRegistry(provider: FakeDisplayProvider([.fixture(1, primary: true)]))
        return (SleepWakeCoordinator(power: power, modules: manager, displays: displays), power, module, manager)
    }

    @Test func AC16_powerEventsDriveTheModules() async {
        let (coordinator, power, module, _) = await make()
        await coordinator.start()

        power.send(.willSleep)
        #expect(await waitUntil { await module.activeHooks == 0 })
        power.send(.didWake)
        #expect(await waitUntil { await module.activeHooks == 1 })
        #expect(await module.startCalls == 2)
        await coordinator.stop()
    }

    @Test func AC16_startingTwiceSubscribesOnce() async {
        let (coordinator, power, module, _) = await make()
        await coordinator.start()
        await coordinator.start()
        #expect(power.activeSubscriptions == 1)

        power.send(.willSleep)
        power.send(.didWake)
        #expect(await waitUntil { await module.startCalls == 2 })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await module.startCalls == 2)
        #expect(await module.activeHooks == 1)
        await coordinator.stop()
    }

    @Test func stopUnsubscribesAndIgnoresLaterEvents() async {
        let (coordinator, power, module, _) = await make()
        await coordinator.start()
        await coordinator.stop()
        #expect(await waitUntil { power.activeSubscriptions == 0 })

        power.send(.willSleep)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await module.activeHooks == 1)
    }

    @Test func wakeRefreshesDisplaysBeforeModulesRestart() async {
        let module = FakeModule(id: .snapping)
        let manager = ModuleManager(
            modules: [module], store: InMemorySettingsStore(.defaults), permissions: allGrantedPermissions()
        )
        await manager.bootstrap()
        let displays = DisplayRegistry(provider: FakeDisplayProvider([.fixture(1, primary: true)]))
        #expect(await displays.snapshot().isEmpty) // never started: knows nothing yet
        let power = FakePowerProvider()
        let coordinator = SleepWakeCoordinator(power: power, modules: manager, displays: displays)
        await coordinator.start()

        power.send(.willSleep)
        power.send(.didWake)
        #expect(await waitUntil { await displays.snapshot().count == 1 })
        #expect(await waitUntil { await module.startCalls == 2 })
        await coordinator.stop()
    }
}

/// Real modules against fake OS adapters: no duplicated chords, listeners or leases after sleep/wake.
@Suite struct SleepWakeIntegrationTests {
    @Test func AC16_realModulesRecoverWithoutDuplicatedHooks() async throws {
        let f = await WindowFixture()
        f.source.setApps([AppInfo(pid: 100, bundleID: "com.example.a")])
        f.source.setWindows(100, [RawWindow.fixture(pid: 100, serial: 1), RawWindow.fixture(pid: 100, serial: 2)])
        f.source.setFocused(WindowToken(pid: 100, serial: 1))

        let hotkeys = FakeHotKeyBackend()
        let shortcuts = ShortcutService(backend: hotkeys)
        let modifiers = FakeModifierBackend()
        let actions = WindowActionService(
            registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: FakeWindowMutator()
        )
        let profile = ProfileService(shortcuts: shortcuts, store: InMemoryProfileStore())
        await profile.load()
        let controller = SwitcherController(
            shortcuts: shortcuts, input: InputEventService(backend: modifiers), registry: f.registry,
            actions: actions, presenter: FakeSwitcherPresenter()
        )
        let manager = ModuleManager(
            modules: [
                SwitcherModule(controller: controller, profile: profile),
                SnappingModule(shortcuts: shortcuts, registry: f.registry, actions: actions, profile: profile),
            ],
            store: InMemorySettingsStore(.defaults), permissions: f.permissions
        )
        await manager.bootstrap()
        let chordsBefore = hotkeys.activeChords
        #expect(chordsBefore.count == 21)
        #expect(f.source.activeSubscriptions == 1)

        let power = FakePowerProvider()
        let coordinator = SleepWakeCoordinator(power: power, modules: manager, displays: f.displays)
        await coordinator.start()

        for _ in 0..<3 {
            power.send(.willSleep)
            #expect(await waitUntil { hotkeys.activeCount == 0 })
            // The source subscription ends when its stream's termination handler runs, which can follow the
            // task cancellation by a scheduler hop. Wait for it the same way the wake half below does.
            #expect(await waitUntil { f.source.activeSubscriptions == 0 })
            #expect(!modifiers.isRunning)

            power.send(.didWake)
            #expect(await waitUntil { hotkeys.activeCount == 21 })
            #expect(await waitUntil { f.source.activeSubscriptions == 1 })
        }
        #expect(hotkeys.activeChords == chordsBefore)
        #expect(f.source.activeSubscriptions == 1)
        #expect(await profile.statuses().filter { $0.binding.feature != .clipboardHistory && $0.binding.feature != .menuBarDeclutter }.allSatisfy { $0.state == .registered })

        await coordinator.stop()
        await manager.shutdown()
        #expect(hotkeys.activeCount == 0)
        #expect(f.source.activeSubscriptions == 0)
    }
}
