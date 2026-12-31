import Foundation
import Testing
@testable import MacMiterCore

private final class FailingBackupDisk: BackupDisk, @unchecked Sendable {
    var failedURL: URL?
    var contents: [URL: Data] = [:]
    var failRollbackURL: URL?
    var rollbackData: Data?

    func read(_ url: URL, maxBytes: Int) throws -> Data? {
        if let data = contents[url], data.count > maxBytes { throw SettingsBackupError.invalidSize }
        return contents[url]
    }
    func write(_ data: Data?, to url: URL) throws {
        if url == failedURL { failedURL = nil; throw CocoaError(.fileWriteNoPermission) }
        if url == failRollbackURL, data == rollbackData { throw CocoaError(.fileWriteNoPermission) }
        contents[url] = data
    }
}

@Suite struct SettingsBackupTests {
    private let root = URL(filePath: "/local/MacMiter")
    private let chord = KeyChord(keyCode: KeyCode.z, modifiers: [.control, .option, .shift])

    private func coordinator(_ disk: FailingBackupDisk) -> SettingsBackupCoordinator {
        SettingsBackupCoordinator(profile: root.appending(path: "profile.json"), snap: root.appending(path: "snap-settings.json"),
                                  templates: root.appending(path: "snap-layouts.json"), journal: root.appending(path: "recovery.json"), disk: disk)
    }

    @Test func exportHasOnlyPortableFieldsAndImportDoesNotSwitchProfileOrEnableDrag() throws {
        let disk = FailingBackupDisk()
        let profileURL = root.appending(path: "profile.json")
        let snapURL = root.appending(path: "snap-settings.json")
        let profile = ProfileConfig(activeProfile: .windowsFamiliar)
        let selected = UUID()
        disk.contents[profileURL] = try JSONEncoder().encode(profile)
        disk.contents[snapURL] = try JSONEncoder().encode(SnapSettings(outerMargin: 6, edgeSnappingEnabled: false, activeCustomLayoutID: selected))
        let backup = coordinator(disk)
        let encoded = try backup.makeExport()
        let text = try #require(String(data: encoded, encoding: .utf8))
        for forbidden in ["activeProfile", "edgeSnappingEnabled", "activeCustomLayoutID", "clipboard", "displayID", "title", "/local/"] {
            #expect(!text.contains(forbidden))
        }
        var doc = try PortableSettings.decode(encoded)
        doc.geometry.outerMargin = 30
        doc.shortcuts = [PortableShortcut(profile: .nativeMacPlus, binding: .snapLeftHalf, chord: chord)]
        let baseline = disk.contents
        let plan = try backup.preview(doc, sections: Set(BackupSection.allCases))
        #expect(disk.contents == baseline)
        try backup.stage(plan)
        #expect(disk.contents[snapURL] == baseline[snapURL])
        let ticket = try #require(try backup.beginStartup())
        let updated = try JSONDecoder().decode(SnapSettings.self, from: #require(disk.contents[snapURL]))
        #expect(!updated.edgeSnappingEnabled)
        #expect(updated.activeCustomLayoutID == selected)
        #expect(updated.outerMargin == 30)
        #expect(try JSONDecoder().decode(ProfileConfig.self, from: #require(disk.contents[profileURL])).activeProfile == .windowsFamiliar)
        try backup.complete(ticket)
        #expect(try backup.phase() == .applied)
    }

    @Test func rejectsReservedDuplicateUnknownAndOversizedInputs() throws {
        let backup = coordinator(FailingBackupDisk())
        var doc = try PortableSettings.decode(backup.makeExport())
        #expect(throws: (any Error).self) { try PortableSettings.decode(Data(repeating: 32, count: 1_100_000)) }
        doc.shortcuts = [PortableShortcut(profile: .nativeMacPlus, binding: BindingID("unknown"), chord: chord)]
        #expect(throws: (any Error).self) { try backup.preview(doc, sections: [.shortcuts]) }
        doc.shortcuts = [.init(profile: .nativeMacPlus, binding: .snapLeftHalf, chord: KeyChord(keyCode: KeyCode.q, modifiers: .command))]
        #expect(throws: (any Error).self) { try backup.preview(doc, sections: [.shortcuts]) }
        doc.shortcuts = [.init(profile: .nativeMacPlus, binding: .snapLeftHalf, chord: chord),
                         .init(profile: .nativeMacPlus, binding: .snapRightHalf, chord: chord)]
        #expect(throws: (any Error).self) { try backup.preview(doc, sections: [.shortcuts]) }
        doc.shortcuts = []
        doc.schemaVersion = 99
        #expect(throws: (any Error).self) { try PortableSettings.decode(JSONEncoder().encode(doc)) }
    }

    @Test func interruptedOrFailedWritesRestoreTheOriginalFilesOnNextStartup() throws {
        for failWrite in [true, false] {
            let disk = FailingBackupDisk()
            let profileURL = root.appending(path: "profile.json")
            let snapURL = root.appending(path: "snap-settings.json")
            let backup = coordinator(disk)
            let baseline = try JSONEncoder().encode(SnapSettings.defaults)
            disk.contents[snapURL] = baseline
            var doc = try PortableSettings.decode(backup.makeExport())
            doc.geometry.outerMargin = 40
            doc.shortcuts = [.init(profile: .nativeMacPlus, binding: .snapLeftHalf, chord: chord)]
            try backup.stage(backup.preview(doc, sections: [.shortcuts, .geometry]))
            if failWrite {
                disk.failedURL = snapURL
                #expect(throws: (any Error).self) { try backup.beginStartup() }
            } else { #expect(try backup.beginStartup() != nil) }
            #expect(try backup.beginStartup() == nil)
            #expect(disk.contents[profileURL] == nil)
            #expect(disk.contents[snapURL] == baseline)
            #expect(try backup.phase() == .reverted)
        }
    }

    @Test func stagedImportRejectsConcurrentEditsAndSupportsExplicitRestore() throws {
        let disk = FailingBackupDisk()
        let backup = coordinator(disk)
        let snapURL = root.appending(path: "snap-settings.json")
        var doc = try PortableSettings.decode(backup.makeExport())
        doc.geometry.outerMargin = 50
        try backup.stage(backup.preview(doc, sections: [.geometry]))
        let intervening = try JSONEncoder().encode(SnapSettings(outerMargin: 12))
        disk.contents[snapURL] = intervening
        #expect(throws: (any Error).self) { try backup.beginStartup() }
        #expect(disk.contents[snapURL] == intervening)
        try backup.cancelQueued()
        try backup.stage(backup.preview(doc, sections: [.geometry]))
        try backup.complete(#require(try backup.beginStartup()))
        try backup.queuePreviousSettings()
        try backup.complete(#require(try backup.beginStartup()))
        #expect(disk.contents[snapURL] == intervening)
    }

    @Test func failedRollbackKeepsJournalAndCanRecoverAfterStorageBecomesWritable() throws {
        let disk = FailingBackupDisk()
        let backup = coordinator(disk)
        let profileURL = root.appending(path: "profile.json")
        let snapURL = root.appending(path: "snap-settings.json")
        var doc = try PortableSettings.decode(backup.makeExport())
        doc.geometry.outerMargin = 14
        doc.shortcuts = [.init(profile: .nativeMacPlus, binding: .snapLeftHalf, chord: chord)]
        try backup.stage(backup.preview(doc, sections: [.shortcuts, .geometry]))
        disk.failedURL = snapURL
        disk.failRollbackURL = profileURL
        #expect(throws: SettingsBackupError.recoveryRequired) { try backup.beginStartup() }
        #expect(try backup.phase() == .applying)
        #expect(disk.contents[profileURL] != nil)
        disk.failRollbackURL = nil
        #expect(try backup.beginStartup() == nil)
        #expect(try backup.phase() == .reverted)
        #expect(disk.contents[profileURL] == nil)
    }

    @Test func externalHotkeyRejectionCanRollBackThroughExistingProfileLifecycle() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let profileURL = directory.appending(path: "profile.json")
        let backup = SettingsBackupCoordinator(profile: profileURL, snap: directory.appending(path: "snap.json"),
                                               templates: directory.appending(path: "templates.json"), journal: directory.appending(path: "journal.json"))
        var doc = try PortableSettings.decode(backup.makeExport())
        doc.shortcuts = [.init(profile: .nativeMacPlus, binding: .snapLeftHalf, chord: chord)]
        try backup.stage(backup.preview(doc, sections: [.shortcuts]))
        let ticket = try #require(try backup.beginStartup())
        let backend = FakeHotKeyBackend()
        backend.rejectFromOS(chord)
        let shortcuts = ShortcutService(backend: backend)
        let profile = ProfileService(shortcuts: shortcuts, store: FileProfileStore(fileURL: profileURL))
        await profile.load()
        await profile.activate(.snapping)
        let failures = await profile.statuses().filter { entry in
            if case .failed = entry.state { return ticket.checkBindings.contains(entry.binding.id) }
            return false
        }
        #expect(failures.map(\.binding.id) == [.snapLeftHalf])
        await profile.shutdown()
        try backup.rollBack(ticket)
        await profile.load()
        await profile.activate(.snapping)
        #expect(await shortcuts.chord(for: .snapLeftHalf) != chord)
        #expect(await shortcuts.chord(for: .snapLeftHalf) != nil)
        await profile.shutdown()
    }


    @Test func templateImportCannotReanimateAnUnavailableDragLayout() throws {
        let disk = FailingBackupDisk()
        let backup = coordinator(disk)
        let target = CustomSnapLayout.twoColumnsEqual
        let snapURL = root.appending(path: "snap-settings.json")
        let templatesURL = root.appending(path: "snap-layouts.json")
        disk.contents[snapURL] = try JSONEncoder().encode(SnapSettings(edgeSnappingEnabled: true, activeCustomLayoutID: target.id))
        disk.contents[templatesURL] = try JSONEncoder().encode(CustomSnapLayoutSnapshot(layouts: [.fourQuarters]))
        var doc = try PortableSettings.decode(backup.makeExport())
        doc.templates = [target, .threeColumnsEqual]
        try backup.stage(backup.preview(doc, sections: [.templates]))
        try backup.complete(#require(try backup.beginStartup()))
        let bytes = try #require(disk.contents[templatesURL])
        let imported = try JSONDecoder().decode(CustomSnapLayoutSnapshot.self, from: bytes)
        #expect(imported.layouts.map(\.id) == [CustomSnapLayout.threeColumnsEqual.id])
    }

}
