import Foundation
import Testing
@testable import MacMiterCore

private actor ShelfOpenerFixture: ShelfApplicationOpening {
    let app: ShelfApplication?
    let rejectsOpen: Bool
    var opened: [URL] = []

    init(_ app: ShelfApplication?, rejectsOpen: Bool = false) {
        self.app = app
        self.rejectsOpen = rejectsOpen
    }

    func resolve(bundleID: String) async -> ShelfApplication? { app }
    func open(_ app: ShelfApplication) async throws {
        opened.append(app.url)
        if rejectsOpen { throw CocoaError(.fileReadNoPermission) }
    }
}

@Suite struct WindowShelfTests {
    @Test func pinsAreOptInDeduplicatedOrderedAndReversible() {
        var shelf = WindowShelfPreferences(pinnedBundles: ["com.example.One", "COM.EXAMPLE.ONE", "com.example.Two", "/invalid.app"])
        #expect(!shelf.enabled)
        #expect(shelf.pinnedBundles == ["com.example.One", "com.example.Two"])
        let insertedDuplicate = shelf.pin("com.example.one")
        let moved = shelf.move("com.example.two", by: -1)
        let movedPastStart = shelf.move("com.example.two", by: -1)
        #expect(!insertedDuplicate)
        #expect(moved)
        #expect(!movedPastStart)
        #expect(shelf.pinnedBundles == ["com.example.Two", "com.example.One"])
        let removed = shelf.unpin("COM.example.one")
        #expect(removed)
        #expect(shelf.pinnedBundles == ["com.example.Two"])
    }

    @Test func shelfSettingsRoundTripWithoutApplicationPathsAndProtectFutureSchema() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = FileWindowShelfStore(fileURL: file)
        #expect(try !store.load().enabled)
        let preferences = WindowShelfPreferences(enabled: true, pinnedBundles: ["com.example.Editor"])
        try store.save(preferences)
        #expect(try store.load() == preferences)
        let future = Data(#"{"schemaVersion":99,"enabled":true,"pinnedBundles":["com.example.Editor"]}"#.utf8)
        try future.write(to: file)
        #expect(throws: (any Error).self) { try store.load() }
        #expect(try Data(contentsOf: file) == future)
    }

    @Test func launchRequiresEnabledPinAndMatchingLocalApplication() async {
        let id = "com.example.Editor"
        let url = URL(filePath: "/Applications/Editor.app")
        let app = ShelfApplication(bundleID: id, name: "Editor", url: url)
        let backend = ShelfOpenerFixture(app)
        let service = ShelfLaunchService(opener: backend)
        #expect(await service.launch(id, in: WindowShelfPreferences(pinnedBundles: [id])) == .notPinned)
        #expect(await service.launch(id, in: WindowShelfPreferences(enabled: true)) == .notPinned)
        #expect(await backend.opened.isEmpty)
        let enabled = WindowShelfPreferences(enabled: true, pinnedBundles: [id])
        #expect(await service.launch(id.lowercased(), in: enabled) == .opened)
        #expect(await backend.opened == [url])
        let wrong = ShelfOpenerFixture(.init(bundleID: "different.App", name: "Other", url: url))
        #expect(await ShelfLaunchService(opener: wrong).launch(id, in: enabled) == .unavailable)
        #expect(await wrong.opened.isEmpty)
        let missing = ShelfOpenerFixture(nil)
        #expect(await ShelfLaunchService(opener: missing).launch(id, in: enabled) == .unavailable)
        let rejected = ShelfOpenerFixture(app, rejectsOpen: true)
        #expect(await ShelfLaunchService(opener: rejected).launch(id, in: enabled) == .failed)
    }

    @Test func openWindowsAreSeparateAndPermissionGated() {
        func window(_ pid: pid_t, _ capabilities: WindowCapabilities = [.focus]) -> WindowDescriptor {
            WindowDescriptor(id: WindowID(), bundleID: "com.example.Editor", pid: pid, title: nil, frame: .zero,
                             displayID: nil, isMinimized: false, capabilities: capabilities)
        }
        let a = window(1), b = window(1), own = window(2), notFocusable = window(3, [])
        let input = [own, a, notFocusable, b]
        #expect(WindowShelfRows.windows(input, excludingPID: 2, accessibility: .notGranted).isEmpty)
        #expect(WindowShelfRows.windows(input, excludingPID: 2, accessibility: .granted) == [a, b])
    }

    @Test func shelfFocusUsesTheLiveRegistryWithoutLaunchingTheApp() async throws {
        let f = await WindowFixture()
        let token = WindowToken(pid: 10, serial: 1)
        let bundle = "com.example.Editor"
        f.source.setApps([AppInfo(pid: token.pid, bundleID: bundle)])
        f.source.setWindows(token.pid, [.fixture(pid: token.pid, serial: token.serial)])
        await f.registry.retain()
        let opener = ShelfOpenerFixture(ShelfApplication(bundleID: bundle, name: "Editor", url: URL(filePath: "/Applications/Editor.app")))
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator)
        let rows = await WindowShelfRows.windows(f.registry.snapshot(), excludingPID: 99, accessibility: .granted)
        let selected = try #require(rows.first?.id)
        #expect(await actions.perform(.focus, on: selected) == .success)
        #expect(mutator.calls == [.focus(token)])
        #expect(await opener.opened.isEmpty)
        f.checker.revoke(.accessibility)
        #expect(await actions.perform(.focus, on: selected) == .permissionDenied)
        let prefs = WindowShelfPreferences(enabled: true, pinnedBundles: [bundle])
        #expect(await ShelfLaunchService(opener: opener).launch(bundle, in: prefs) == .opened)
        await f.registry.release()
        await f.displays.stop()
    }


    @Test func appGroupsPreserveFirstOccurrenceAndWindowOrder() {
        func window(pid: pid_t, bundle: String?) -> WindowDescriptor {
            WindowDescriptor(id: WindowID(), bundleID: bundle, pid: pid, title: nil, frame: .zero,
                             displayID: nil, isMinimized: false, capabilities: [.focus])
        }
        let first = window(pid: 1, bundle: "local.Editor")
        let browser = window(pid: 2, bundle: "local.Browser")
        let second = window(pid: 3, bundle: "LOCAL.EDITOR")
        let unnamed = window(pid: 4, bundle: nil)
        let unrelated = window(pid: 5, bundle: nil)
        let groups = WindowShelfRows.groups([first, browser, second, unnamed, unrelated])
        #expect(groups.map(\.id) == [.bundle("local.editor"), .bundle("local.browser"), .process(4), .process(5)])
        #expect(groups.map { $0.windows.map(\.id) } == [[first.id, second.id], [browser.id], [unnamed.id], [unrelated.id]])
    }

    @Test func commandsRespectWindowCapabilitiesAndSnappingToggle() {
        func window(_ capabilities: WindowCapabilities, minimized: Bool = false) -> WindowDescriptor {
            WindowDescriptor(id: WindowID(), bundleID: nil, pid: 7, title: nil, frame: .zero,
                             displayID: nil, isMinimized: minimized, capabilities: capabilities)
        }
        let eligible = window([.focus, .close, .move, .resize])
        let minimized = window(eligible.capabilities, minimized: true)
        let fixed = window([.focus, .move])
        #expect(WindowShelfCommand.close.isAvailable(for: minimized, snappingEnabled: false))
        #expect(!WindowShelfCommand.close.isAvailable(for: fixed, snappingEnabled: true))
        #expect(!WindowShelfCommand.snapLeft.isAvailable(for: fixed, snappingEnabled: true))
        #expect(!WindowShelfCommand.moveNext.isAvailable(for: minimized, snappingEnabled: true))
        #expect(!WindowShelfCommand.movePrevious.isAvailable(for: eligible, snappingEnabled: false))
        #expect(WindowShelfCommand.snapRight.isAvailable(for: eligible, snappingEnabled: true))
        #expect(WindowShelfCommand.snapLeft.action == .snap(.leftHalf))
        #expect(WindowShelfCommand.moveNext.action == .moveToNextDisplay)
    }

    @Test func shelfPreviewResultsRequireTheCurrentSelectionAndPermission() {
        let id = WindowID()
        #expect(WindowShelfPreviewPolicy.canDisplay(requested: id, selected: id,
                                                     previewsEnabled: true, screenRecording: .granted))
        #expect(!WindowShelfPreviewPolicy.canDisplay(requested: id, selected: WindowID(),
                                                      previewsEnabled: true, screenRecording: .granted))
        #expect(!WindowShelfPreviewPolicy.canDisplay(requested: id, selected: id,
                                                      previewsEnabled: false, screenRecording: .granted))
        #expect(!WindowShelfPreviewPolicy.canDisplay(requested: id, selected: id,
                                                      previewsEnabled: true, screenRecording: .notGranted))
    }


    @Test func shelfArrangementAndCloseApplyOnlyToTheSelectedLiveWindow() async throws {
        let f = await WindowFixture()
        let pid: pid_t = 42
        let other = RawWindow.fixture(pid: pid, serial: 1, title: "Other")
        let picked = RawWindow.fixture(pid: pid, serial: 2, title: "Selected")
        f.source.setApps([AppInfo(pid: pid, bundleID: "local.Editor")])
        f.source.setWindows(pid, [other, picked])
        await f.registry.retain()
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator)
        let selected = try #require(await f.registry.snapshot().first { $0.title == "Selected" })
        #expect(await actions.perform(WindowShelfCommand.snapLeft.action, on: selected.id) == .success)
        #expect(mutator.calls == [.setFrame(.init(x: 0, y: 25, width: 720, height: 875), picked.token)])
        #expect(await actions.perform(WindowShelfCommand.close.action, on: selected.id) == .success)
        #expect(mutator.calls.last == .close(picked.token))
        f.source.setWindows(pid, [other])
        await f.registry.refresh(pid: pid)
        #expect(await actions.perform(WindowShelfCommand.moveNext.action, on: selected.id) == .staleWindow)
        #expect(mutator.calls.count == 2)
        await f.registry.release()
        await f.displays.stop()
    }

}
