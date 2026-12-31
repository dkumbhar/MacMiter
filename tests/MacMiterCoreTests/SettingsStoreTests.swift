import Foundation
import Testing
@testable import MacMiterCore

@Suite struct SettingsStoreTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("macmiter-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    @Test func defaultsKeepDockLockOff() {
        let defaults = AppSettings.defaults
        #expect(defaults.schemaVersion == AppSettings.currentSchemaVersion)
        #expect(!defaults.enabledModules.contains(.dockLock))
        #expect(defaults.enabledModules.contains(.windowSwitcher))
        #expect(defaults.enabledModules.contains(.snapping))
        #expect(defaults.enabledModules.contains(.previews))
    }

    @Test func defaultsEnableOnlyAuthorizedModules() {
        let enabled = AppSettings.defaults.enabledModules
        #expect(enabled == [.windowSwitcher, .snapping, .previews, .clipboardHistory, .workspaceLayouts, .menuBarDeclutter])
    }

    @Test func defaultsKeepDeferredStubModulesOff() {
        let enabled = AppSettings.defaults.enabledModules
        #expect(!enabled.contains(.finderEnhancements))
        #expect(!enabled.contains(.dockLock))
    }

    @Test func onlyDockLockIsExperimentalAndStubsAreDeferred() {
        #expect(FeatureID.allCases.filter(\.isExperimental) == [.dockLock])
        #expect(Set(FeatureID.allCases.filter(\.isDeferred))
            == [.finderEnhancements])
    }

    @Test func missingFileReturnsDefaults() throws {
        let store = FileSettingsStore(fileURL: tempFile())
        #expect(try store.load() == AppSettings.defaults)
    }

    @Test func roundTripPersistsChanges() throws {
        let url = tempFile()
        let store = FileSettingsStore(fileURL: url)
        var settings = AppSettings.defaults
        settings.enabledModules.remove(.snapping)
        settings.enabledModules.insert(.dockLock)
        try store.save(settings)
        #expect(try FileSettingsStore(fileURL: url).load() == settings)
    }

    @Test func corruptFileIsSetAsideAndDefaultsReturned() throws {
        let url = tempFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        let store = FileSettingsStore(fileURL: url)
        #expect(try store.load() == AppSettings.defaults)
        let aside = url.appendingPathExtension("unreadable")
        #expect(FileManager.default.fileExists(atPath: aside.path))
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func newerSchemaIsSetAsideNotOverwritten() throws {
        let url = tempFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let future = #"{"schemaVersion": 999, "enabledModules": ["snapping"]}"#
        try Data(future.utf8).write(to: url)
        let store = FileSettingsStore(fileURL: url)
        #expect(try store.load() == AppSettings.defaults)
        let aside = url.appendingPathExtension("unreadable")
        #expect(try String(contentsOf: aside, encoding: .utf8) == future)
    }

    @Test func unknownFeatureIdsAreDropped() throws {
        let url = tempFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let json = #"{"schemaVersion": 1, "enabledModules": ["snapping", "someFutureModule"]}"#
        try Data(json.utf8).write(to: url)
        let loaded = try FileSettingsStore(fileURL: url).load()
        #expect(loaded.enabledModules == [.snapping])
    }
}
