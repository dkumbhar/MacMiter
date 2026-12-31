import Foundation
import Testing
@testable import MacMiterCore

@Suite struct WindowScopeTests {
    let sameBundleOtherProcess = WindowScopeTests.fixture(21, "local.Editor", 2)
    let currentOnOtherDisplay = WindowScopeTests.fixture(20, "local.Editor", 2)
    let currentOnFocusedDisplay = WindowScopeTests.fixture(20, "local.Editor", 1)
    let unidentified = WindowScopeTests.fixture(22, nil, 1)

    private static func fixture(_ pid: pid_t, _ bundle: String?, _ display: DisplayID?) -> WindowDescriptor {
        WindowDescriptor(id: WindowID(), bundleID: bundle, pid: pid, title: nil, frame: .zero,
                         displayID: display, isMinimized: false, capabilities: [.focus])
    }

    @Test func appScopeUsesProcessAndPreservesMRU() {
        let windows = [sameBundleOtherProcess, currentOnOtherDisplay, currentOnFocusedDisplay, unidentified]
        let context = WindowScopeContext(frontmostPID: 20, focusedDisplay: 1)
        #expect(WindowScope.currentApp.filter(windows, context: context) == [currentOnOtherDisplay, currentOnFocusedDisplay])
    }

    @Test func displayScopeUsesFocusedDisplayAndUnmatchedScopeNeverBroadens() {
        let windows = [currentOnOtherDisplay, unidentified, currentOnFocusedDisplay]
        let context = WindowScopeContext(frontmostPID: 20, focusedDisplay: 1)
        #expect(WindowScope.focusedDisplay.filter(windows, context: context) == [unidentified, currentOnFocusedDisplay])
        let missing = WindowScopeContext(frontmostPID: nil, focusedDisplay: nil)
        #expect(WindowScope.currentApp.filter(windows, context: missing).isEmpty)
        #expect(WindowScope.focusedDisplay.filter(windows, context: missing).isEmpty)
        #expect(WindowScope.all.filter(windows, context: missing) == windows)
    }

    @Test func exclusionsApplyAcrossProcessesAndPreserveUnknownIdentifiers() {
        let windows = [currentOnFocusedDisplay, unidentified, sameBundleOtherProcess]
        let context = WindowScopeContext(frontmostPID: 20, focusedDisplay: 1)
        let preferences = SwitcherPreferences(excludedBundles: ["LOCAL.Editor"])
        #expect(WindowScope.all.filter(windows, context: context, preferences: preferences) == [unidentified])
        #expect(WindowScope.currentApp.filter(windows, context: context, preferences: preferences).isEmpty)
    }

    @Test func localSettingsPersistOnlyNormalizedIdentifiersAndRejectFutureSchema() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = FileSwitcherPreferencesStore(fileURL: file)
        #expect(try store.load().excludedBundles.isEmpty)
        try store.save(SwitcherPreferences(excludedBundles: ["Local.Editor", "local.editor", "", "/some/application/path"]))
        #expect(try store.load().excludedBundles == ["local.editor"])
        let future = Data(#"{"schemaVersion":99,"excludedBundles":["local.editor"]}"#.utf8)
        try future.write(to: file)
        #expect(throws: (any Error).self) { try store.load() }
        #expect(try Data(contentsOf: file) == future)
    }
}
