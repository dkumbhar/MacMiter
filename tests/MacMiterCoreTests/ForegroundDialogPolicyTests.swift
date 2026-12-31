import Foundation
import Testing

/// Wiring checks only. AppKit window-server ordering and keyboard focus still need an on-device run.
@Suite struct ForegroundDialogPolicyTests {
    private let sourceDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/MacMiterApp")

    private func source(_ name: String) throws -> String {
        try String(contentsOf: sourceDirectory.appending(path: name + ".swift"), encoding: .utf8)
    }

    @Test(arguments: ["FindWindowPanel", "ClipboardPanel", "KeyboardZonesPanel", "SnapAssistPanel", "TilingPanel", "WindowShelfPanel"])
    func interactivePickersUseTheCommonForegroundPresentation(_ name: String) throws {
        let contents = try source(name)
        #expect(contents.contains("presentInFront("))
        #expect(contents.contains("ForegroundPickerPanel") || contents.contains("KeyboardPickerPanel"))
    }

    @Test func settingsDoesNotBringUnrelatedWindowsForward() throws {
        #expect(!(try source("SettingsView")).contains("NSApp.windows"))
    }

    @Test(arguments: ["SettingsBackupView", "FindWindowSettings"])
    func nativeSettingsFileDialogsUseTheParentSheetPath(_ name: String) throws {
        #expect(try source(name).contains("ForegroundDialogs.chooseFile("))
    }

    @Test(arguments: ["SwitcherPanel", "SnapPreviewPresenter"])
    func passiveOverlaysDoNotBecomeKey(_ name: String) throws {
        let contents = try source(name)
        #expect(contents.contains("canBecomeKey: Bool { false }"))
        #expect(!contents.contains("presentInFront("))
    }
}
