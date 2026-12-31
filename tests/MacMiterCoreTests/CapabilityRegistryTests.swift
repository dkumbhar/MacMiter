import Foundation
import Testing
@testable import MacMiterCore

@Suite struct CapabilityRegistryTests {
    private struct Fixture {
        let checker: FakePermissionChecker
        let permissions: PermissionService
        let store: InMemorySettingsStore
        let module: FakeModule
        let manager: ModuleManager
        let registry: CapabilityRegistry
    }

    private func makeFixture(
        granted: Set<PermissionKind> = [],
        settings: AppSettings = .defaults,
        osMajor: Int = 27,
        failOnStart: Bool = false
    ) async -> Fixture {
        let checker = FakePermissionChecker(granted: granted)
        let permissions = PermissionService(checker: checker)
        let store = InMemorySettingsStore(settings)
        let module = FakeModule(id: .snapping, failOnStart: failOnStart)
        let manager = ModuleManager(modules: [module], store: store, permissions: permissions)
        await manager.bootstrap()
        let registry = CapabilityRegistry(
            modules: manager,
            osVersion: OperatingSystemVersion(majorVersion: osMajor, minorVersion: 0, patchVersion: 0)
        )
        return Fixture(checker: checker, permissions: permissions, store: store, module: module,
                       manager: manager, registry: registry)
    }

    /// AC-01 (automated part): without Accessibility the feature is gated, explained, and nothing started.
    @Test func AC01_deniedAccessibilityGatesFeatureWithExplanation() async {
        let f = await makeFixture()
        let status = await f.registry.status(for: .snapping)
        #expect(status.kind == .permissionRequired(.accessibility))
        #expect(status.reason.contains("Accessibility"))
        #expect(await f.module.startCalls == 0)
    }

    /// AC-02 (automated part): granting permission updates capabilities and starts the enabled module.
    @Test func AC02_grantingAccessibilityMakesFeatureAvailable() async {
        let f = await makeFixture()
        await f.permissions.startMonitoring()
        f.checker.grant(.accessibility)
        _ = await f.permissions.refresh()

        let started = await waitUntil { await f.manager.state(for: .snapping) == .running }
        #expect(started)
        #expect(await f.registry.status(for: .snapping).kind == .available)
        #expect(await f.module.activeHooks == 1)
        await f.permissions.stopMonitoring()
    }

    /// AC-03 (automated part): revoking while running stops the hook, no crash, and explains recovery.
    @Test func AC03_revokingWhileRunningStopsHookAndExplains() async {
        let f = await makeFixture(granted: [.accessibility])
        #expect(await f.module.activeHooks == 1)

        f.checker.revoke(.accessibility)
        _ = await f.permissions.refresh()

        let stopped = await waitUntil { await f.module.activeHooks == 0 }
        #expect(stopped)
        let status = await f.registry.status(for: .snapping)
        #expect(status.kind == .permissionRequired(.accessibility))
        #expect(status.reason.contains("System Settings"))
    }

    @Test func regrantAfterRevokeRestartsModuleOnce() async {
        let f = await makeFixture(granted: [.accessibility])
        f.checker.revoke(.accessibility)
        _ = await f.permissions.refresh()
        #expect(await waitUntil { await f.module.activeHooks == 0 })

        f.checker.grant(.accessibility)
        _ = await f.permissions.refresh()
        #expect(await waitUntil { await f.module.activeHooks == 1 })
        #expect(await f.module.startCalls == 2)
    }

    @Test func userDisabledFeatureReportsDisabled() async {
        let f = await makeFixture(granted: [.accessibility])
        try? await f.manager.setEnabled(.snapping, false)
        #expect(await f.registry.status(for: .snapping).kind == .disabled)
    }

    @Test func featureWithoutImplementationReportsDisabledNotAvailable() async {
        let f = await makeFixture(granted: [.accessibility])
        #expect(await f.registry.status(for: .windowSwitcher).kind == .disabled)
    }

    @Test func experimentalDockLockIsDisabledByDefault() async {
        let f = await makeFixture(granted: [.accessibility])
        #expect(await f.registry.status(for: .dockLock).kind == .disabled)
    }

    @Test func deferredStubModulesAreDisabledByDefault() async {
        let f = await makeFixture(granted: [.accessibility, .screenRecording])
        #expect(await f.registry.status(for: .finderEnhancements).kind == .disabled)
    }

    @Test func minimumDeploymentMatchesCapabilityGate() throws {
        let manifest = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Package.swift")
        let source = try String(contentsOf: manifest, encoding: .utf8)
        #expect(source.contains(".macOS(\"\(FeatureRequirements.minimumOSMajorVersion).0\")"))
    }

    @Test func oldOSReportsUnsupported() async {
        let f = await makeFixture(granted: [.accessibility], osMajor: 13)
        let status = await f.registry.status(for: .snapping)
        #expect(status.kind == .unsupportedOS)
        #expect(status.reason.contains("14"))
    }

    @Test func startFailureReportsFailedWithoutRetryLoop() async {
        let f = await makeFixture(granted: [.accessibility], failOnStart: true)
        #expect(await f.registry.status(for: .snapping).kind == .failed)
        // A permission event must not retry a failed module automatically.
        f.checker.revoke(.accessibility)
        _ = await f.permissions.refresh()
        f.checker.grant(.accessibility)
        _ = await f.permissions.refresh()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await f.module.startCalls == 1)
    }
}
