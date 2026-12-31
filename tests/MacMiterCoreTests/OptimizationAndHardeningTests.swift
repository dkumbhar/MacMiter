import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

/// Regression tests for the cached search/switcher state, the per-drag configuration read, and the
/// settings-file hardening. Each test pins behaviour that the optimisation or fix must not change.

@Suite struct WindowSearchCacheTests {
    private func candidate(_ app: String, _ title: String?) -> WindowSearchCandidate {
        WindowSearchCandidate(id: WindowID(), appName: app, title: title, isMinimized: false)
    }

    @Test func replacingCandidatesRefoldsTextSoNewTitlesAreSearchable() {
        let first = candidate("Pages", "Draft")
        var picker = WindowSearchState()
        picker.replaceCandidates([first])
        picker.updateQuery("résumé")
        #expect(picker.results.isEmpty)

        // Same window, renamed. The cached folded text must come from the new list, not the old one.
        let renamed = WindowSearchCandidate(id: first.id, appName: "Pages", title: "Résumé", isMinimized: false)
        picker.replaceCandidates([renamed])
        #expect(picker.results == [renamed])
    }

    @Test func cachedFoldingMatchesAccentAndCaseInsensitiveRanking() {
        let exact = candidate("Pages", "Café")
        let prefix = candidate("Safari", "Cafe Menu")
        let substring = candidate("Notes", "My CAFÉ list")
        var picker = WindowSearchState()
        picker.replaceCandidates([substring, prefix, exact])
        picker.updateQuery("cafe")
        #expect(picker.results.map(\.id) == [exact.id, prefix.id, substring.id])
    }

    @Test func manyKeystrokesOverALargeListGiveTheSameResultsAsAFreshState() {
        let list = (0..<300).map { candidate("App\($0 % 7)", "Report \($0) é") }
        var incremental = WindowSearchState()
        incremental.replaceCandidates(list)
        for prefix in ["r", "re", "rep", "repo", "report 1"] { incremental.updateQuery(prefix) }

        var fresh = WindowSearchState()
        fresh.replaceCandidates(list)
        fresh.updateQuery("report 1")
        #expect(incremental.results == fresh.results)
        #expect(incremental.selectedID == fresh.selectedID)
    }
}

@Suite struct SwitcherStateCacheTests {
    @Test func filteredListIsRebuiltWhenAWindowIsRemovedWithAFilterActive() {
        let a = descriptor(title: "Xcode - One")
        let b = descriptor(title: "Safari")
        let c = descriptor(title: "Xcode - Two")
        var state = SwitcherState(windows: [a, b, c])
        state.setFilter("xcode")
        #expect(state.visibleWindows == [a, c])
        state.advance(forward: true)
        #expect(state.selected == c)

        state.remove(a.id)
        #expect(state.visibleWindows == [c])
        #expect(state.selected == c)

        state.remove(c.id)
        #expect(state.visibleWindows.isEmpty)
        #expect(state.isEmpty)
        #expect(state.selected == nil)
    }

    @Test func clearingTheFilterRestoresEveryWindowInOrder() {
        let all = (0..<5).map { descriptor(title: "W\($0)") }
        var state = SwitcherState(windows: all)
        state.setFilter("W3")
        #expect(state.visibleWindows == [all[3]])
        state.setFilter("   ")
        #expect(state.visibleWindows == all)
    }

    @Test func initialFilterIsAppliedBeforeTheFirstSelection() {
        let all = [descriptor(title: "Mail"), descriptor(title: "Notes"), descriptor(title: "Notes 2")]
        let state = SwitcherState(windows: all, filterQuery: "notes")
        #expect(state.visibleWindows == [all[1], all[2]])
        #expect(state.selected == all[2])
    }

    @Test func equalStatesCompareEqualAfterTheSameEdits() {
        let all = (0..<4).map { descriptor(title: "Doc \($0)", id: WindowID()) }
        var lhs = SwitcherState(windows: all)
        var rhs = SwitcherState(windows: all)
        lhs.setFilter("doc"); rhs.setFilter("doc")
        lhs.advance(forward: true); rhs.advance(forward: true)
        #expect(lhs == rhs)
    }
}

/// A settings store that counts reads and can change its value between drags.
private final class CountingSnapSettingsStore: SnapSettingsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: SnapSettings
    private var reads = 0
    init(_ value: SnapSettings) { self.value = value }
    var loadCount: Int { lock.withLock { reads } }
    func set(_ new: SnapSettings) { lock.withLock { value = new } }
    func load() throws -> SnapSettings { lock.withLock { reads += 1; return value } }
    func save(_ settings: SnapSettings) throws { lock.withLock { value = settings } }
}

@Suite struct EdgeDragConfigurationTests {
    private func makeService(_ store: CountingSnapSettingsStore) async -> (EdgeDragSnappingService, FakeSnapPreviewPresenter, WindowFixture) {
        let f = await WindowFixture()
        let presenter = FakeSnapPreviewPresenter()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions,
                                          mutator: FakeWindowMutator())
        let service = EdgeDragSnappingService(displays: f.displays, registry: f.registry, actions: actions,
                                              observer: FakeDragObserver(), presenter: presenter,
                                              settingsStore: store, layoutStore: InMemoryCustomSnapLayoutStore())
        return (service, presenter, f)
    }

    @Test func settingsAreReadOncePerDragNotOncePerEvent() async throws {
        let store = CountingSnapSettingsStore(SnapSettings(edgeSnappingEnabled: true))
        let (service, _, f) = await makeService(store)
        try await service.start()
        for x in stride(from: 400.0, to: 600.0, by: 10) { await service.handle(.dragged(CGPoint(x: x, y: 300))) }
        #expect(store.loadCount == 1)
        await service.handle(.ended(CGPoint(x: 600, y: 300)))
        #expect(store.loadCount == 1)
        await service.stop(); await f.displays.stop()
    }

    @Test func aSettingChangedBetweenDragsTakesEffectOnTheNextDrag() async throws {
        let store = CountingSnapSettingsStore(SnapSettings(edgeSnappingEnabled: true))
        let (service, presenter, f) = await makeService(store)
        try await service.start()

        await service.handle(.dragged(CGPoint(x: 5, y: 300)))
        #expect(presenter.visible)
        await service.handle(.ended(CGPoint(x: 400, y: 300)))

        store.set(SnapSettings(edgeSnappingEnabled: false))
        await service.handle(.dragged(CGPoint(x: 5, y: 300)))
        #expect(!presenter.visible)
        #expect(store.loadCount == 2)
        await service.stop(); await f.displays.stop()
    }

    @Test func restartingTheServiceReloadsConfiguration() async throws {
        let store = CountingSnapSettingsStore(SnapSettings(edgeSnappingEnabled: true))
        let (service, _, f) = await makeService(store)
        try await service.start()
        await service.handle(.dragged(CGPoint(x: 400, y: 300)))
        await service.stop()
        try await service.start()
        await service.handle(.dragged(CGPoint(x: 400, y: 300)))
        #expect(store.loadCount == 2)
        await service.stop(); await f.displays.stop()
    }
}

@Suite struct SetAsideTests {
    private func tempFile(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("macmiter-aside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    @Test func anEarlierUnreadableBackupIsNeverDeleted() throws {
        let url = try tempFile("settings.json")
        try Data("first corrupt".utf8).write(to: url)
        #expect(try FileSettingsStore(fileURL: url).load() == .defaults)
        try Data("second corrupt".utf8).write(to: url)
        #expect(try FileSettingsStore(fileURL: url).load() == .defaults)

        let first = url.appendingPathExtension("unreadable")
        let second = url.appendingPathExtension("unreadable.2")
        #expect(try String(contentsOf: first, encoding: .utf8) == "first corrupt")
        #expect(try String(contentsOf: second, encoding: .utf8) == "second corrupt")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func everyFileBackedStoreKeepsEarlierBackups() throws {
        func check(_ name: String, _ load: (URL) throws -> Void) throws {
            let url = try tempFile(name)
            for attempt in 1...3 {
                try Data("corrupt \(attempt)".utf8).write(to: url)
                try load(url)
            }
            let fm = FileManager.default
            #expect(fm.fileExists(atPath: url.appendingPathExtension("unreadable").path), "\(name)")
            #expect(fm.fileExists(atPath: url.appendingPathExtension("unreadable.2").path), "\(name)")
            #expect(fm.fileExists(atPath: url.appendingPathExtension("unreadable.3").path), "\(name)")
        }
        try check("snap.json") { _ = try FileSnapSettingsStore(fileURL: $0).load() }
        try check("layouts.json") { _ = try FileCustomSnapLayoutStore(fileURL: $0).load() }
        try check("menubar.json") { _ = try FileMenuBarDeclutterSettingsStore(fileURL: $0).load() }
        try check("profile.json") { _ = try FileProfileStore(fileURL: $0).load() }
        try check("workspace.json") { _ = try FileWorkspaceLayoutStore(fileURL: $0).load() }
        try check("history.json") { _ = try FileClipboardStore(fileURL: $0).load() }
        try check("clipboard-settings.json") { _ = try FileClipboardSettingsStore(fileURL: $0).load() }
    }
}

@Suite struct MenuBarAutoHideClampTests {
    private func decode(_ seconds: String) throws -> MenuBarDeclutterSettings {
        let json = #"{"schemaVersion":1,"isCollapsed":false,"autoHideSeconds":\#(seconds),"expandOnHover":false,"startCollapsedOnLaunch":true}"#
        return try JSONDecoder().decode(MenuBarDeclutterSettings.self, from: Data(json.utf8))
    }

    @Test func decodedValuesAreClampedLikeTheInitializer() throws {
        #expect(try decode("-5").autoHideSeconds == 0)
        #expect(try decode("15").autoHideSeconds == 15)
        #expect(try decode("1e300").autoHideSeconds == MenuBarDeclutterSettings.maxAutoHideSeconds)
    }

    @Test func nonFiniteValuesAreClamped() {
        #expect(MenuBarDeclutterSettings(autoHideSeconds: .infinity).autoHideSeconds == MenuBarDeclutterSettings.maxAutoHideSeconds)
        #expect(MenuBarDeclutterSettings(autoHideSeconds: -.infinity).autoHideSeconds == 0)
        #expect(MenuBarDeclutterSettings(autoHideSeconds: .nan).autoHideSeconds == 0)
    }

    @Test func aHugeDecodedValueCanStartTheAutoHideTimerWithoutTrapping() async throws {
        let settings = try decode("1e300")
        let store = InMemoryMenuBarDeclutterSettingsStore(initial: settings)
        let service = MenuBarDeclutterService(presenter: NoopMenuBarPresenter(), store: store, sleeper: ImmediateSleeper(), osVersion: OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 0))
        try await service.start()
        await service.setCollapsed(false)
        #expect(await service.isCurrentlyCollapsed() == false)
        await service.stop()
    }

    @Test func updateSettingsClampsAnUnclampedValue() async throws {
        let store = InMemoryMenuBarDeclutterSettingsStore(initial: .defaults)
        let service = MenuBarDeclutterService(presenter: NoopMenuBarPresenter(), store: store, sleeper: ImmediateSleeper(), osVersion: OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 0))
        var requested = MenuBarDeclutterSettings.defaults
        requested.autoHideSeconds = 1e300
        await service.updateSettings(requested)
        #expect(await service.getSettings().autoHideSeconds == MenuBarDeclutterSettings.maxAutoHideSeconds)
        #expect(try store.load().autoHideSeconds == MenuBarDeclutterSettings.maxAutoHideSeconds)
    }
}

private struct ImmediateSleeper: MenuBarDeclutterSleeping {
    func sleep(for duration: Duration) async throws { try await Task.sleep(for: .seconds(3600)) }
}

private final class NoopMenuBarPresenter: MenuBarDeclutterPresenting, @unchecked Sendable {
    func setCollapsed(_ collapsed: Bool) async {}
    func showStatusItems() async {}
    func hideStatusItems() async {}
}
