import Foundation
import MacMiterCore
import Testing
@testable import MacMiterApp

private struct SaveFailure: Error {}

private final class AppSettingsMemory: SettingsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value = AppSettings.defaults
    var failSaves = false
    func load() throws -> AppSettings { lock.withLock { value } }
    func save(_ settings: AppSettings) throws {
        try lock.withLock {
            if failSaves { throw SaveFailure() }
            value = settings
        }
    }
}

private final class AllowAll: PermissionChecking, @unchecked Sendable {
    func isGranted(_ kind: PermissionKind) -> Bool { true }
    func requestPrompt(_ kind: PermissionKind) {}
}

private final class NoPermissions: PermissionChecking, @unchecked Sendable {
    func isGranted(_ kind: PermissionKind) -> Bool { false }
    func requestPrompt(_ kind: PermissionKind) {}
}

private actor StubModule: AppModule {
    nonisolated let id: FeatureID
    init(_ id: FeatureID) { self.id = id }
    func start() async throws {}
    func stop() async {}
}

@Suite @MainActor struct ModulesViewModelTests {
    private func makeModel(checker: any PermissionChecking = AllowAll(), store: AppSettingsMemory = AppSettingsMemory())
        -> (ModulesViewModel, ModuleManager) {
        let permissions = PermissionService(checker: checker)
        let manager = ModuleManager(modules: FeatureID.allCases.map { StubModule($0) }, store: store, permissions: permissions)
        return (ModulesViewModel(manager: manager, permissions: permissions, capabilities: CapabilityRegistry(modules: manager)), manager)
    }

    @Test func everyFeatureHasARowAfterStart() async {
        let (model, _) = makeModel()
        await model.start()
        #expect(Set(model.rows.map(\.id)) == Set(FeatureID.allCases))
        #expect(model.permissionRows.count == PermissionKind.allCases.count)
        await model.shutdown()
    }

    @Test func togglingAModuleUpdatesItsRow() async {
        let (model, manager) = makeModel()
        await model.start()
        let target = FeatureID.dockLock
        await model.setEnabled(target, true)
        #expect(model.rows.first { $0.id == target }?.isEnabled == true)
        #expect(await manager.isEnabled(target))
        await model.setEnabled(target, false)
        #expect(model.rows.first { $0.id == target }?.isEnabled == false)
        #expect(model.errorMessage == nil)
        await model.shutdown()
    }

    @Test func aFailedSaveIsReportedButTheChangeStillApplies() async {
        let store = AppSettingsMemory()
        let (model, manager) = makeModel(store: store)
        await model.start()
        store.failSaves = true
        await model.setEnabled(.dockLock, true)
        #expect(model.errorMessage == "Your change is active, but it could not be saved.")
        #expect(await manager.isEnabled(.dockLock))
        await model.shutdown()
    }

    @Test func thePermissionWatchIsReplacedNotStackedAndStopsWhenSettingsCloses() async {
        let (model, _) = makeModel()
        await model.start()
        model.watchForPermissionChanges(checks: 1000, interval: .milliseconds(5))
        model.watchForPermissionChanges(checks: 1000, interval: .milliseconds(5))
        #expect(model.isWatchingForPermissionChanges)
        model.stopWatchingForPermissionChanges()
        #expect(!model.isWatchingForPermissionChanges)
        await model.shutdown()
    }

    @Test func shutdownStopsAnyPermissionWatch() async {
        let (model, _) = makeModel()
        await model.start()
        model.watchForPermissionChanges(checks: 1000, interval: .milliseconds(5))
        await model.shutdown()
        #expect(!model.isWatchingForPermissionChanges)
    }

    @Test func missingPermissionsAreFlagged() async {
        let (model, _) = makeModel(checker: NoPermissions())
        await model.start()
        #expect(model.hasMissingPermissions)
        await model.shutdown()
    }
}

private final class ProfileMemory: ProfileStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value = ProfileConfig.defaults
    var failSaves = false
    func load() throws -> ProfileConfig { lock.withLock { value } }
    func save(_ config: ProfileConfig) throws {
        try lock.withLock {
            if failSaves { throw SaveFailure() }
            value = config
        }
    }
}

private final class AcceptAllHotKeys: HotKeyBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var chords: [UInt32: KeyChord] = [:]
    func register(_ chord: KeyChord, token: UInt32) -> Bool {
        lock.withLock {
            guard !chords.values.contains(chord) else { return false }
            chords[token] = chord
            return true
        }
    }
    func unregister(token: UInt32) { lock.withLock { _ = chords.removeValue(forKey: token) } }
    func setPressHandler(_ handler: @escaping @Sendable (UInt32) -> Void) {}
}

@Suite @MainActor struct ProfileViewModelTests {
    private func makeModel() -> (ProfileViewModel, ProfileMemory) {
        let store = ProfileMemory()
        let service = ProfileService(shortcuts: ShortcutService(backend: AcceptAllHotKeys()), store: store)
        return (ProfileViewModel(service: service), store)
    }

    @Test func rowsMatchTheActiveProfileCatalog() async {
        let (model, _) = makeModel()
        await model.start()
        #expect(model.active == .nativeMacPlus)
        #expect(model.rows.count == ProfileCatalog.bindings(for: .nativeMacPlus).count)
        #expect(!model.groupedRows.isEmpty)
        #expect(model.groupedRows.flatMap(\.rows).count == model.rows.count)
        await model.shutdown()
    }

    @Test func switchingProfilesRebuildsRows() async {
        let (model, _) = makeModel()
        await model.start()
        await model.select(.windowsFamiliar)
        #expect(model.active == .windowsFamiliar)
        #expect(model.rows.count == ProfileCatalog.bindings(for: .windowsFamiliar).count)
        await model.shutdown()
    }

    @Test func overridesAreTrackedAndResetClearsThem() async {
        let (model, _) = makeModel()
        await model.start()
        guard let binding = ProfileCatalog.bindings(for: .nativeMacPlus).first else { Issue.record("no bindings"); return }
        let chord = KeyChord(keyCode: KeyCode.w, modifiers: [.control, .option, .command, .shift])
        let result = await model.setOverride(chord, for: binding.id)
        #expect(result == .registered)
        #expect(model.hasCustomOverrides)
        await model.resetOverrides()
        #expect(!model.hasCustomOverrides)
        await model.shutdown()
    }
}
