import Foundation
import Testing
@testable import MacMiterCore

/// Test double that models a module owning one "hook" (tap/listener) while running.
actor FakeModule: AppModule {
    nonisolated let id: FeatureID
    private(set) var activeHooks = 0
    private(set) var startCalls = 0
    private(set) var stopCalls = 0
    private let failOnStart: Bool

    struct StartFailure: Error {}

    init(id: FeatureID, failOnStart: Bool = false) {
        self.id = id
        self.failOnStart = failOnStart
    }

    func start() async throws {
        startCalls += 1
        if failOnStart { throw StartFailure() }
        activeHooks += 1
    }

    func stop() async {
        stopCalls += 1
        activeHooks = max(0, activeHooks - 1)
    }
}

@Suite struct ModuleLifecycleTests {
    @Test func bootstrapStartsOnlyEnabledModules() async throws {
        let store = InMemorySettingsStore(AppSettings(enabledModules: [.snapping]))
        let switcher = FakeModule(id: .windowSwitcher)
        let snapping = FakeModule(id: .snapping)
        let manager = ModuleManager(modules: [switcher, snapping], store: store, permissions: allGrantedPermissions())
        await manager.bootstrap()

        #expect(await manager.state(for: .snapping) == .running)
        #expect(await manager.state(for: .windowSwitcher) == .stopped)
        #expect(await snapping.activeHooks == 1)
        #expect(await switcher.activeHooks == 0)
        #expect(await switcher.startCalls == 0)
    }

    @Test func disablingStopsHookAndPersists() async throws {
        let store = InMemorySettingsStore(.defaults)
        let snapping = FakeModule(id: .snapping)
        let manager = ModuleManager(modules: [snapping], store: store, permissions: allGrantedPermissions())
        await manager.bootstrap()
        #expect(await snapping.activeHooks == 1)

        try await manager.setEnabled(.snapping, false)
        #expect(await snapping.activeHooks == 0)
        #expect(await manager.state(for: .snapping) == .stopped)
        #expect(!store.current.enabledModules.contains(.snapping))
    }

    @Test func enablingTwiceStartsOnce() async throws {
        let store = InMemorySettingsStore(AppSettings(enabledModules: []))
        let snapping = FakeModule(id: .snapping)
        let manager = ModuleManager(modules: [snapping], store: store, permissions: allGrantedPermissions())
        await manager.bootstrap()

        try await manager.setEnabled(.snapping, true)
        try await manager.setEnabled(.snapping, true)
        #expect(await snapping.startCalls == 1)
        #expect(await snapping.activeHooks == 1)
    }

    /// AC-17: disable a module, restart the app; its hook stays stopped and the setting persists.
    @Test func AC17_disabledModuleStaysOffAfterRestart() async throws {
        let store = InMemorySettingsStore(.defaults)

        let firstRun = FakeModule(id: .previews)
        let manager1 = ModuleManager(modules: [firstRun], store: store, permissions: allGrantedPermissions())
        await manager1.bootstrap()
        try await manager1.setEnabled(.previews, false)
        await manager1.shutdown()

        let secondRun = FakeModule(id: .previews)
        let manager2 = ModuleManager(modules: [secondRun], store: store, permissions: allGrantedPermissions())
        await manager2.bootstrap()
        #expect(await secondRun.startCalls == 0)
        #expect(await secondRun.activeHooks == 0)
        #expect(await manager2.isEnabled(.previews) == false)
    }

    @Test func startFailureIsReportedAndLeavesNoHook() async throws {
        let store = InMemorySettingsStore(AppSettings(enabledModules: [.snapping]))
        let broken = FakeModule(id: .snapping, failOnStart: true)
        let manager = ModuleManager(modules: [broken], store: store, permissions: allGrantedPermissions())
        await manager.bootstrap()

        guard case .failed = await manager.state(for: .snapping) else {
            Issue.record("expected .failed state")
            return
        }
        #expect(await broken.activeHooks == 0)
    }

    @Test func shutdownStopsEveryRunningModule() async throws {
        let store = InMemorySettingsStore(.defaults)
        let a = FakeModule(id: .snapping)
        let b = FakeModule(id: .previews)
        let manager = ModuleManager(modules: [a, b], store: store, permissions: allGrantedPermissions())
        await manager.bootstrap()
        await manager.shutdown()

        #expect(await a.activeHooks == 0)
        #expect(await b.activeHooks == 0)
        #expect(await manager.state(for: .snapping) == .stopped)
    }

    @Test func unregisteredModuleIsUnavailableButIntentPersists() async throws {
        let store = InMemorySettingsStore(.defaults)
        let manager = ModuleManager(modules: [], store: store, permissions: allGrantedPermissions())
        await manager.bootstrap()
        #expect(await manager.state(for: .windowSwitcher) == .unavailable)

        try await manager.setEnabled(.windowSwitcher, false)
        #expect(!store.current.enabledModules.contains(.windowSwitcher))
        #expect(await manager.state(for: .windowSwitcher) == .unavailable)
    }

    @Test func dockLockIsOffUnlessExplicitlyEnabled() async throws {
        let store = InMemorySettingsStore(.defaults)
        let dock = FakeModule(id: .dockLock)
        let manager = ModuleManager(modules: [dock], store: store, permissions: allGrantedPermissions())
        await manager.bootstrap()
        #expect(await dock.startCalls == 0)
        #expect(await manager.state(for: .dockLock) == .stopped)
    }

    @Test func deferredStubModulesAreOffUnlessExplicitlyEnabled() async throws {
        let store = InMemorySettingsStore(.defaults)
        let stubs = [
            FakeModule(id: .finderEnhancements),
        ]
        let manager = ModuleManager(modules: stubs, store: store, permissions: allGrantedPermissions())
        await manager.bootstrap()
        for stub in stubs {
            #expect(await stub.startCalls == 0)
            #expect(await manager.state(for: stub.id) == .stopped)
        }
    }

    @Test func authorizedExtendedModulesStartByDefault() async throws {
        let store = InMemorySettingsStore(.defaults)
        let clipboard = FakeModule(id: .clipboardHistory)
        let layouts = FakeModule(id: .workspaceLayouts)
        let manager = ModuleManager(modules: [clipboard, layouts], store: store, permissions: allGrantedPermissions())
        await manager.bootstrap()
        #expect(await clipboard.startCalls == 1)
        #expect(await layouts.startCalls == 1)
    }

    @Test func settingsSaveFailureIsThrownAndStateStillApplied() async throws {
        let store = InMemorySettingsStore(.defaults)
        store.failSaves = true
        let snapping = FakeModule(id: .snapping)
        let manager = ModuleManager(modules: [snapping], store: store, permissions: allGrantedPermissions())
        await manager.bootstrap()

        await #expect(throws: (any Error).self) {
            try await manager.setEnabled(.snapping, false)
        }
        #expect(await snapping.activeHooks == 0)
    }
}
