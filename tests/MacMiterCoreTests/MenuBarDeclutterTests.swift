// tests/MacMiterCoreTests/MenuBarDeclutterTests.swift
// SPDX-License-Identifier: MIT

import Foundation
import MacMiterCore
import Testing

/// The separator and chevron only ship on macOS 26 and earlier; macOS 27 uses the built-in controls instead.
/// Tests of that behavior pin the version so they do not depend on the Mac running them.
private let separatorMacOS = OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 0)

private final class MockMenuBarDeclutterPresenter: MenuBarDeclutterPresenting, @unchecked Sendable {
    private let lock = NSLock()
    var isCollapsed: Bool = true
    var areItemsVisible: Bool = false
    var toggleHandler: (@Sendable () -> Void)?

    func setCollapsed(_ collapsed: Bool) async {
        lock.withLock { self.isCollapsed = collapsed }
    }

    func showStatusItems() async {
        lock.withLock { self.areItemsVisible = true }
    }

    func hideStatusItems() async {
        lock.withLock { self.areItemsVisible = false }
    }

    func setToggleHandler(_ handler: @escaping @Sendable () -> Void) async {
        lock.withLock { self.toggleHandler = handler }
    }

    func simulateUserToggle() {
        let handler = lock.withLock { self.toggleHandler }
        handler?()
    }
}

private actor ManualMenuBarSleeper: MenuBarDeclutterSleeping {
    private var continuations: [CheckedContinuation<Void, Error>] = []
    var pendingCount: Int { continuations.count }

    func sleep(for duration: Duration) async throws {
        try await withCheckedThrowingContinuation { continuation in continuations.append(continuation) }
    }

    func releaseNext() {
        guard !continuations.isEmpty else { return }
        continuations.removeFirst().resume()
    }
}

@Suite("Menu Bar Declutter Tests")
struct MenuBarDeclutterTests {

    @Test("Default settings are valid")
    func testDefaultSettings() {
        let defaults = MenuBarDeclutterSettings.defaults
        #expect(defaults.isCollapsed == true)
        #expect(defaults.autoHideSeconds == 10.0)
        #expect(defaults.expandOnHover == false)
        #expect(defaults.startCollapsedOnLaunch == true)
    }

    @Test("Settings serialization and deserialization")
    func testSettingsSerialization() throws {
        let settings = MenuBarDeclutterSettings(
            isCollapsed: false,
            autoHideSeconds: 15.0,
            expandOnHover: true,
            startCollapsedOnLaunch: false
        )
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(MenuBarDeclutterSettings.self, from: data)

        #expect(decoded.isCollapsed == false)
        #expect(decoded.autoHideSeconds == 15.0)
        #expect(decoded.expandOnHover == true)
        #expect(decoded.startCollapsedOnLaunch == false)
    }

    @Test("In-memory and file stores load and save")
    func testStores() async throws {
        let memoryStore = InMemoryMenuBarDeclutterSettingsStore()
        let initial = try memoryStore.load()
        #expect(initial == .defaults)

        var updated = initial
        updated.isCollapsed = false
        updated.autoHideSeconds = 12.0
        try memoryStore.save(updated)

        let reloaded = try memoryStore.load()
        #expect(reloaded.isCollapsed == false)
        #expect(reloaded.autoHideSeconds == 12.0)

        let tempURL = FileManager.default.temporaryDirectory.appending(path: "test-menubar-\(UUID()).json")
        let fileStore = FileMenuBarDeclutterSettingsStore(fileURL: tempURL)
        try fileStore.save(updated)
        let fromFile = try fileStore.load()
        #expect(fromFile.isCollapsed == false)
        #expect(fromFile.autoHideSeconds == 12.0)
        try? FileManager.default.removeItem(at: tempURL)
    }

    @Test("Service lifecycle starts and stops presenter")
    func testServiceLifecycle() async throws {
        let presenter = MockMenuBarDeclutterPresenter()
        let store = InMemoryMenuBarDeclutterSettingsStore()
        let service = MenuBarDeclutterService(presenter: presenter, store: store, osVersion: separatorMacOS)

        let initialRunning = await service.isServiceRunning()
        #expect(initialRunning == false)

        try await service.start()
        let isRunningAfterStart = await service.isServiceRunning()
        #expect(isRunningAfterStart == true)

        let presenterVisible = presenter.areItemsVisible
        #expect(presenterVisible == true)

        await service.stop()
        let isRunningAfterStop = await service.isServiceRunning()
        #expect(isRunningAfterStop == false)

        let presenterVisibleAfterStop = presenter.areItemsVisible
        #expect(presenterVisibleAfterStop == false)
    }

    @Test func profileShortcutFollowsModuleLifecycleAndProfileChanges() async throws {
        let backend = FakeHotKeyBackend()
        let shortcuts = ShortcutService(backend: backend)
        let profile = ProfileService(shortcuts: shortcuts, store: InMemoryProfileStore())
        let service = MenuBarDeclutterService(
            presenter: MockMenuBarDeclutterPresenter(), store: InMemoryMenuBarDeclutterSettingsStore(), profile: profile
        )
        #expect(await shortcuts.chord(for: .menuBarToggle) == nil)
        try await service.start()
        let native = try #require(await shortcuts.chord(for: .menuBarToggle))
        #expect(backend.activeChords == [native])
        try await profile.setProfile(.windowsFamiliar)
        let familiar = try #require(await shortcuts.chord(for: .menuBarToggle))
        #expect(familiar != native)
        #expect(backend.activeChords == [familiar])
        await service.stop()
        #expect(await shortcuts.chord(for: .menuBarToggle) == nil)
        #expect(backend.activeChords.isEmpty)
    }

    @Test func disablingAutoHideCancelsPreviouslyScheduledCollapse() async throws {
        let store = InMemoryMenuBarDeclutterSettingsStore(initial: .init(autoHideSeconds: 5))
        let sleeper = ManualMenuBarSleeper()
        let service = MenuBarDeclutterService(presenter: MockMenuBarDeclutterPresenter(), store: store, sleeper: sleeper, osVersion: separatorMacOS)
        try await service.start()
        var expanded = await service.getSettings()
        expanded.isCollapsed = false
        await service.updateSettings(expanded)
        #expect(await waitUntil { await sleeper.pendingCount == 1 })
        expanded.autoHideSeconds = 0
        await service.updateSettings(expanded)
        await sleeper.releaseNext()
        try await Task.sleep(for: .milliseconds(10))
        #expect(await service.isCurrentlyCollapsed() == false)
        await service.stop()
    }

    @Test("Service toggles expand and collapse state")
    func testToggleExpandCollapse() async throws {
        let presenter = MockMenuBarDeclutterPresenter()
        let store = InMemoryMenuBarDeclutterSettingsStore()
        let service = MenuBarDeclutterService(presenter: presenter, store: store, osVersion: separatorMacOS)

        try await service.start()
        #expect(await service.isCurrentlyCollapsed() == true)
        #expect(presenter.isCollapsed == true)

        await service.toggle()
        #expect(await service.isCurrentlyCollapsed() == false)
        #expect(presenter.isCollapsed == false)

        await service.toggle()
        #expect(await service.isCurrentlyCollapsed() == true)
        #expect(presenter.isCollapsed == true)

        await service.setCollapsed(false)
        #expect(await service.isCurrentlyCollapsed() == false)
        #expect(presenter.isCollapsed == false)
    }

    @Test("Updating settings updates presenter and persists")
    func testUpdateSettings() async throws {
        let presenter = MockMenuBarDeclutterPresenter()
        let store = InMemoryMenuBarDeclutterSettingsStore()
        let service = MenuBarDeclutterService(presenter: presenter, store: store, osVersion: separatorMacOS)

        try await service.start()

        var newSettings = MenuBarDeclutterSettings.defaults
        newSettings.isCollapsed = false
        await service.updateSettings(newSettings)

        let current = await service.getSettings()
        #expect(current.isCollapsed == false)
        #expect(presenter.isCollapsed == false)
    }

    @Test("Auto-hide timer collapses automatically when configured")
    func testAutoHideTimer() async throws {
        let presenter = MockMenuBarDeclutterPresenter()
        let store = InMemoryMenuBarDeclutterSettingsStore()
        let sleeper = ManualMenuBarSleeper()
        let service = MenuBarDeclutterService(presenter: presenter, store: store, sleeper: sleeper, osVersion: separatorMacOS)
        var settings = MenuBarDeclutterSettings.defaults
        settings.autoHideSeconds = 5
        try store.save(settings)
        try await service.start()
        await service.setCollapsed(false)
        #expect(await service.isCurrentlyCollapsed() == false)
        #expect(await waitUntil { await sleeper.pendingCount == 1 })
        await sleeper.releaseNext()
        #expect(await waitUntil { await service.isCurrentlyCollapsed() })
        #expect(presenter.isCollapsed == true)
        await service.stop()
    }
}

// MARK: - macOS 27: the built-in menu bar controls replace MacMiter's separator

@Suite("Menu Bar Declutter on macOS 27")
struct MenuBarDeclutterMacOS27Tests {
    private let macOS26 = OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 0)
    private let macOS27 = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 1)

    @Test("macOS 27 and later do not show MacMiter's separator or chevron")
    func separatorIsNotShownOnMacOS27() async throws {
        let presenter = MockMenuBarDeclutterPresenter()
        let service = MenuBarDeclutterService(
            presenter: presenter, store: InMemoryMenuBarDeclutterSettingsStore(), sleeper: ManualMenuBarSleeper(),
            osVersion: macOS27
        )
        try await service.start()
        #expect(presenter.areItemsVisible == false)
        #expect(await service.isServiceRunning())
        #expect(await service.nativeControlsReason() != nil)
        await service.stop()
    }

    @Test("macOS 26 keeps the existing separator and chevron")
    func separatorIsShownOnMacOS26() async throws {
        let presenter = MockMenuBarDeclutterPresenter()
        let service = MenuBarDeclutterService(
            presenter: presenter, store: InMemoryMenuBarDeclutterSettingsStore(), sleeper: ManualMenuBarSleeper(),
            osVersion: macOS26
        )
        try await service.start()
        #expect(presenter.areItemsVisible == true)
        #expect(await service.nativeControlsReason() == nil)
        await service.stop()
    }

    @Test("On macOS 27 a toggle does not change the collapsed state the user sees")
    func toggleIsANoOpOnMacOS27() async throws {
        let presenter = MockMenuBarDeclutterPresenter()
        let service = MenuBarDeclutterService(
            presenter: presenter, store: InMemoryMenuBarDeclutterSettingsStore(), sleeper: ManualMenuBarSleeper(),
            osVersion: macOS27
        )
        try await service.start()
        await service.toggle()
        #expect(presenter.isCollapsed == true)
        #expect(await service.isCurrentlyCollapsed() == true)
        await service.stop()
    }

    @Test("The built-in guidance names the real macOS 27 controls")
    func guidanceNamesTheBuiltInControls() {
        let text = MenuBarDeclutterService.builtInGuidance
        #expect(text.contains("Allow in the Menu Bar"))
        #expect(text.contains("⌘"))
        #expect(text.contains("Show Hidden Menu Bar Items"))
        #expect(text.localizedCaseInsensitiveContains("cannot choose") || text.localizedCaseInsensitiveContains("can't choose"))
    }
}
