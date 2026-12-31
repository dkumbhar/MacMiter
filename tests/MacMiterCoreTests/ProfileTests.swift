import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

final class InMemoryProfileStore: ProfileStore, @unchecked Sendable {
    struct SaveFailure: Error {}
    private let lock = NSLock()
    private var config: ProfileConfig
    private var shouldFail = false

    init(_ config: ProfileConfig = .defaults) { self.config = config }

    var current: ProfileConfig { lock.withLock { config } }
    var failSaves: Bool {
        get { lock.withLock { shouldFail } }
        set { lock.withLock { shouldFail = newValue } }
    }

    func load() throws -> ProfileConfig { current }
    func save(_ newValue: ProfileConfig) throws {
        try lock.withLock {
            if shouldFail { throw SaveFailure() }
            config = newValue
        }
    }
}

private func chords(of profile: ProfileID, features: Set<FeatureID> = [.windowSwitcher, .snapping]) -> Set<KeyChord> {
    Set(ProfileCatalog.bindings(for: profile).filter { features.contains($0.feature) }.map(\.chord))
}

@Suite struct ProfileCatalogTests {
    @Test func everyProfileDefinesEveryBindingExactlyOnce() {
        let expected: Set<BindingID> = [
            .switcherNext, .switcherPrevious, .snapLeftHalf, .snapRightHalf, .snapTopLeft, .snapTopRight,
            .snapBottomLeft, .snapBottomRight, .snapMaximize, .snapRestore,
            .snapTopHalf, .snapBottomHalf, .snapLeftThird, .snapCenterThird, .snapRightThird,
            .snapLeftTwoThirds, .snapRightTwoThirds, .snapCenter, .snapAlmostMaximize,
            .snapNextDisplay, .snapPreviousDisplay, .clipboardToggle, .menuBarToggle,
        ]
        for profile in ProfileID.allCases {
            let ids = ProfileCatalog.bindings(for: profile).map(\.id)
            #expect(ids.count == expected.count, "\(profile)")
            #expect(Set(ids) == expected, "\(profile)")
        }
    }

    @Test func noProfileReusesAChordForTwoActions() {
        for profile in ProfileID.allCases {
            let all = ProfileCatalog.bindings(for: profile).map(\.chord)
            #expect(Set(all).count == all.count, "\(profile)")
        }
    }

    /// Guards against shipping a chord the shortcut rules refuse (reserved, no action modifier, duplicate).
    @Test func everyShippedChordPassesShortcutValidation() async {
        for profile in ProfileID.allCases {
            let service = ShortcutService(backend: FakeHotKeyBackend())
            for binding in ProfileCatalog.bindings(for: profile) {
                #expect(
                    await service.register(binding.id, chord: binding.chord) == .registered,
                    "\(profile) \(binding.label) \(binding.chord.displayString)"
                )
            }
        }
    }

    @Test func profilesDifferAndAreDocumented() {
        // The profiles differ in every chord, including the switcher (⌃` for Native, ⌥⇥ for Windows Familiar).
        let allFeatures: Set<FeatureID> = [.windowSwitcher, .snapping, .clipboardHistory, .menuBarDeclutter]
        #expect(chords(of: .nativeMacPlus, features: allFeatures).isDisjoint(with: chords(of: .windowsFamiliar, features: allFeatures)))
        let familiar = ProfileCatalog.bindings(for: .windowsFamiliar)
        #expect(familiar.first { $0.id == .switcherNext }?.chord.displayString == "⌥⇥")
        #expect(familiar.first { $0.id == .switcherPrevious }?.chord.displayString == "⌥⇧⇥")
        let native = ProfileCatalog.bindings(for: .nativeMacPlus)
        #expect(native.first { $0.id == .switcherNext }?.chord.displayString == "⌃`")
        #expect(native.first { $0.id == .snapLeftHalf }?.chord.displayString == "⌃⌥←")
    }

    /// Pins the documented new chords (docs/profiles.md) and that existing ones did not move.
    @Test func expandedSnapChordsMatchTheDocumentedTables() {
        func display(_ profile: ProfileID) -> [BindingID: String] {
            Dictionary(uniqueKeysWithValues: ProfileCatalog.bindings(for: profile).map { ($0.id, $0.chord.displayString) })
        }
        let native = display(.nativeMacPlus)
        let familiar = display(.windowsFamiliar)
        #expect(native[.snapTopHalf] == "⌃⌥↑" && familiar[.snapTopHalf] == "⌃⌘T")
        #expect(native[.snapBottomHalf] == "⌃⌥↓" && familiar[.snapBottomHalf] == "⌃⌘B")
        #expect(native[.snapLeftThird] == "⌃⌥1" && familiar[.snapLeftThird] == "⌃⌘1")
        #expect(native[.snapCenterThird] == "⌃⌥2" && familiar[.snapCenterThird] == "⌃⌘2")
        #expect(native[.snapRightThird] == "⌃⌥3" && familiar[.snapRightThird] == "⌃⌘3")
        #expect(native[.snapLeftTwoThirds] == "⌃⌥E" && familiar[.snapLeftTwoThirds] == "⌃⌘E")
        #expect(native[.snapRightTwoThirds] == "⌃⌥R" && familiar[.snapRightTwoThirds] == "⌃⌘R")
        #expect(native[.snapCenter] == "⌃⌥C" && familiar[.snapCenter] == "⌃⌘C")
        #expect(native[.snapAlmostMaximize] == "⌃⌥A" && familiar[.snapAlmostMaximize] == "⌃⌘A")
        #expect(native[.snapNextDisplay] == "⌃⌥⌘→" && familiar[.snapNextDisplay] == "⌃⇧⌘→")
        #expect(native[.snapPreviousDisplay] == "⌃⌥⌘←" && familiar[.snapPreviousDisplay] == "⌃⇧⌘←")
        // Unchanged chords.
        #expect(native[.snapMaximize] == "⌃⌥↩" && familiar[.snapMaximize] == "⌃⌘↑")
        #expect(native[.snapRestore] == "⌃⌥⌫" && familiar[.snapRestore] == "⌃⌘↓")
        #expect(native[.snapTopLeft] == "⌃⌥U" && familiar[.snapBottomRight] == "⌃⌘K")
    }

    /// The switcher's session keys (Esc, ←, →, W with the commit modifiers) must not collide with snap chords.
    @Test func snapChordsAvoidSwitcherSessionKeys() {
        for profile in ProfileID.allCases {
            let commit = ProfileCatalog.bindings(for: profile).first { $0.id == .switcherNext }!.chord.modifiers
            let session: Set<KeyChord> = [
                KeyChord(keyCode: KeyCode.escape, modifiers: commit),
                KeyChord(keyCode: KeyCode.w, modifiers: commit),
                KeyChord(keyCode: KeyCode.rightArrow, modifiers: commit),
                KeyChord(keyCode: KeyCode.leftArrow, modifiers: commit),
            ]
            let snapChords = chords(of: profile, features: [.snapping])
            // With ⌥ as the commit modifier in both profiles, no session key collides with a snap chord.
            #expect(snapChords.intersection(session).isEmpty, "\(profile)")
        }
    }

    @Test func defaultProfileIsNativeMacPlus() {
        #expect(ProfileConfig.defaults.activeProfile == .nativeMacPlus)
    }
}

@Suite struct ProfileMigrationTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("macmiter-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("profile.json")
    }

    private func write(_ json: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
    }

    @Test func missingFileReturnsTheDefaultProfile() throws {
        #expect(try FileProfileStore(fileURL: tempFile()).load() == .defaults)
    }

    @Test func roundTripPersistsTheChoice() throws {
        let url = tempFile()
        try FileProfileStore(fileURL: url).save(ProfileConfig(activeProfile: .windowsFamiliar))
        #expect(try FileProfileStore(fileURL: url).load().activeProfile == .windowsFamiliar)
    }

    @Test func currentSchemaVersionIsWrittenAndRead() throws {
        let url = tempFile()
        try FileProfileStore(fileURL: url).save(.defaults)
        let json = try String(contentsOf: url, encoding: .utf8)
        #expect(json.contains("\"schemaVersion\" : \(ProfileConfig.currentSchemaVersion)"))
    }

    @Test func v1FileMigratesSafelyPreservingActiveProfileWithEmptyOverrides() throws {
        let url = tempFile()
        try write(#"{"schemaVersion": 1, "activeProfile": "windowsFamiliar"}"#, to: url)
        let loaded = try FileProfileStore(fileURL: url).load()
        #expect(loaded.activeProfile == .windowsFamiliar)
        #expect(loaded.overrides.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable").path))
    }

    @Test func v2RoundTripPersistsOverrides() throws {
        let url = tempFile()
        let customChord = KeyChord(keyCode: KeyCode.h, modifiers: [.control, .option])
        var config = ProfileConfig(activeProfile: .nativeMacPlus)
        config.setOverride(customChord, for: .snapLeftHalf, in: .nativeMacPlus)
        try FileProfileStore(fileURL: url).save(config)

        let loaded = try FileProfileStore(fileURL: url).load()
        #expect(loaded.activeProfile == .nativeMacPlus)
        #expect(loaded.overrides[.nativeMacPlus]?[.snapLeftHalf] == customChord)
    }

    @Test func v2UnknownProfileAndBindingKeysInOverridesAreDroppedSafely() throws {
        let url = tempFile()
        let json = """
        {
            "schemaVersion": 2,
            "activeProfile": "nativeMacPlus",
            "overrides": {
                "futureProfile": { "someBinding": { "keyCode": 1, "modifiers": 6 } },
                "nativeMacPlus": {
                    "snap.leftHalf": { "keyCode": 4, "modifiers": 6 }
                }
            }
        }
        """
        try write(json, to: url)
        let loaded = try FileProfileStore(fileURL: url).load()
        #expect(loaded.activeProfile == .nativeMacPlus)
        #expect(loaded.overrides[.nativeMacPlus]?[.snapLeftHalf] == KeyChord(keyCode: KeyCode.h, modifiers: [.option, .control]))
        #expect(loaded.overrides.count == 1)
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable").path))
    }

    @Test func unknownProfileNameFallsBackToNativeWithoutDroppingTheFile() throws {
        let url = tempFile()
        try write(#"{"schemaVersion": 2, "activeProfile": "someFutureProfile"}"#, to: url)
        #expect(try FileProfileStore(fileURL: url).load().activeProfile == .nativeMacPlus)
        #expect(!FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable").path))
    }

    @Test func unknownExtraKeysAreIgnored() throws {
        let url = tempFile()
        try write(#"{"schemaVersion": 2, "activeProfile": "windowsFamiliar", "futureField": [1, 2]}"#, to: url)
        #expect(try FileProfileStore(fileURL: url).load().activeProfile == .windowsFamiliar)
    }

    @Test func newerSchemaIsSetAsideNotOverwritten() throws {
        let url = tempFile()
        let future = #"{"schemaVersion": 999, "activeProfile": "windowsFamiliar"}"#
        try write(future, to: url)
        #expect(try FileProfileStore(fileURL: url).load() == .defaults)
        #expect(try String(contentsOf: url.appendingPathExtension("unreadable"), encoding: .utf8) == future)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func corruptFileIsSetAsideAndDefaultsReturned() throws {
        let url = tempFile()
        try write("not json", to: url)
        #expect(try FileProfileStore(fileURL: url).load() == .defaults)
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable").path))
    }
}

@Suite struct ProfileServiceTests {
    struct Setup {
        let service: ProfileService
        let backend: FakeHotKeyBackend
        let shortcuts: ShortcutService
        let store: InMemoryProfileStore
    }

    private func setup(_ config: ProfileConfig = .defaults) async -> Setup {
        let backend = FakeHotKeyBackend()
        let shortcuts = ShortcutService(backend: backend)
        let store = InMemoryProfileStore(config)
        let service = ProfileService(shortcuts: shortcuts, store: store)
        await service.load()
        return Setup(service: service, backend: backend, shortcuts: shortcuts, store: store)
    }

    @Test func nothingIsRegisteredUntilAModuleIsActive() async {
        let s = await setup()
        #expect(s.backend.activeCount == 0)
        let states = await s.service.statuses().map(\.state)
        #expect(states.allSatisfy { $0 == .featureOff })
    }

    /// AC-12 (automated part): Windows Familiar activates its documented chords, once each, and none of Native's.
    @Test func AC12_windowsFamiliarRegistersItsDocumentedChordsWithoutDuplicates() async throws {
        let s = await setup()
        await s.service.activate(.windowSwitcher)
        await s.service.activate(.snapping)
        try await s.service.setProfile(.windowsFamiliar)

        #expect(s.backend.activeChords == chords(of: .windowsFamiliar))
        #expect(s.backend.activeCount == 21) // no duplicate registrations
        #expect(s.backend.activeChords.isDisjoint(with: chords(of: .nativeMacPlus, features: [.snapping])))
        #expect(await s.service.statuses().filter { $0.binding.feature != .clipboardHistory && $0.binding.feature != .menuBarDeclutter }.allSatisfy { $0.state == .registered })
        #expect(s.store.current.activeProfile == .windowsFamiliar)
    }

    @Test func applyingTheSameProfileTwiceDoesNotDuplicate() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        try await s.service.setProfile(.windowsFamiliar)
        try await s.service.setProfile(.windowsFamiliar)
        await s.service.activate(.snapping)
        #expect(s.backend.activeCount == 19)
    }

    /// AC-13 (automated part): back to Native Mac+ removes every override and touches nothing else.
    @Test func AC13_switchingBackRemovesOverridesAndPreservesOtherBindings() async throws {
        let s = await setup()
        let unrelated = KeyChord(keyCode: KeyCode.k, modifiers: [.control, .option, .shift])
        _ = await s.shortcuts.register(BindingID("someone.else"), chord: unrelated)
        await s.service.activate(.windowSwitcher)
        await s.service.activate(.snapping)

        try await s.service.setProfile(.windowsFamiliar)
        try await s.service.setProfile(.nativeMacPlus)

        #expect(s.backend.activeChords == chords(of: .nativeMacPlus).union([unrelated]))
        #expect(s.backend.activeChords.isDisjoint(with: chords(of: .windowsFamiliar, features: [.snapping])))
        #expect(await s.service.activeProfile == .nativeMacPlus)
        #expect(s.store.current.activeProfile == .nativeMacPlus)
    }

    /// AC-17 support: a module that is off holds no chord.
    @Test func chordsExistOnlyWhileTheirModuleIsActive() async {
        let s = await setup()
        await s.service.activate(.snapping)
        #expect(s.backend.activeChords == chords(of: .nativeMacPlus, features: [.snapping]))
        await s.service.activate(.windowSwitcher)
        #expect(s.backend.activeCount == 21)
        await s.service.deactivate(.snapping)
        #expect(s.backend.activeChords == chords(of: .nativeMacPlus, features: [.windowSwitcher]))
        await s.service.deactivate(.windowSwitcher)
        #expect(s.backend.activeCount == 0)
    }

    /// AC-14 (automated part): a chord that is taken is reported with its owner and not installed.
    @Test func AC14_conflictIsReportedAndOtherChordsStillWork() async {
        let s = await setup()
        let taken = ProfileCatalog.bindings(for: .nativeMacPlus).first { $0.id == .snapLeftHalf }!.chord
        _ = await s.shortcuts.register(BindingID("custom.thing"), chord: taken)
        await s.service.activate(.snapping)

        let statuses = await s.service.statuses()
        let left = statuses.first { $0.binding.id == .snapLeftHalf }
        #expect(left?.state == .failed(.conflict(with: BindingID("custom.thing"))))
        #expect(await s.shortcuts.chord(for: .snapLeftHalf) == nil) // invalid binding not installed
        #expect(statuses.filter { $0.binding.feature == .snapping && $0.binding.id != .snapLeftHalf }
            .allSatisfy { $0.state == .registered })
    }

    @Test func aConflictIsRetriedAndClearsOnceTheChordIsFree() async {
        let s = await setup()
        let taken = ProfileCatalog.bindings(for: .nativeMacPlus).first { $0.id == .snapLeftHalf }!.chord
        _ = await s.shortcuts.register(BindingID("custom.thing"), chord: taken)
        await s.service.activate(.snapping)
        await s.shortcuts.unregister(BindingID("custom.thing"))
        await s.service.activate(.snapping) // any later reconciliation retries
        #expect(await s.service.statuses().first { $0.binding.id == .snapLeftHalf }?.state == .registered)
    }

    @Test func anOSRefusalIsReportedAsSystemRejected() async {
        let s = await setup()
        let refused = ProfileCatalog.bindings(for: .nativeMacPlus).first { $0.id == .snapMaximize }!.chord
        s.backend.rejectFromOS(refused)
        await s.service.activate(.snapping)
        #expect(await s.service.statuses().first { $0.binding.id == .snapMaximize }?.state == .failed(.systemRejected))
        #expect(s.backend.activeCount == 18)
    }

    @Test func switchingProfilesWhenTheNewChordIsRefusedStillReleasesTheOldOne() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        let refused = ProfileCatalog.bindings(for: .windowsFamiliar).first { $0.id == .snapMaximize }!.chord
        s.backend.rejectFromOS(refused)
        try await s.service.setProfile(.windowsFamiliar)
        #expect(s.backend.activeChords.isDisjoint(with: chords(of: .nativeMacPlus)))
        #expect(s.backend.activeCount == 18)
        #expect(await s.service.statuses().first { $0.binding.id == .snapMaximize }?.state == .failed(.systemRejected))
    }

    @Test func choiceSurvivesARestart() async throws {
        let s = await setup()
        try await s.service.setProfile(.windowsFamiliar)

        let backend = FakeHotKeyBackend()
        let restarted = ProfileService(shortcuts: ShortcutService(backend: backend), store: s.store)
        await restarted.load()
        #expect(await restarted.activeProfile == .windowsFamiliar)
        await restarted.activate(.windowSwitcher)
        #expect(backend.activeChords == chords(of: .windowsFamiliar, features: [.windowSwitcher]))
    }

    @Test func aFailedSaveStillAppliesTheProfileAndReports() async {
        let s = await setup()
        await s.service.activate(.snapping)
        s.store.failSaves = true
        await #expect(throws: InMemoryProfileStore.SaveFailure.self) {
            try await s.service.setProfile(.windowsFamiliar)
        }
        #expect(s.backend.activeChords == chords(of: .windowsFamiliar, features: [.snapping]))
    }

    @Test func shutdownReleasesEveryChord() async {
        let s = await setup()
        await s.service.activate(.windowSwitcher)
        await s.service.activate(.snapping)
        await s.service.shutdown()
        #expect(s.backend.activeCount == 0)
    }

    @Test func updatesAreEmittedWhenBindingsChange() async {
        let s = await setup()
        let updates = await s.service.updates()
        await s.service.activate(.snapping)
        #expect(await nextElement(from: updates) != nil)
    }

    @Test func concurrentOverridesForTwoBindingsCannotBothTakeTheSameChord() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        let shared = KeyChord(keyCode: KeyCode.j, modifiers: [.control, .option, .shift]) // unused by any profile
        async let left = s.service.setOverride(shared, for: .snapLeftHalf)
        async let right = s.service.setOverride(shared, for: .snapRightHalf)
        let results = try await [left, right]
        #expect(results.filter { $0 == .registered }.count == 1)
        let statuses = await s.service.statuses()
        let holders = statuses.filter { $0.binding.chord == shared }.map(\.binding.id)
        #expect(holders.count == 1)
    }

    @Test func anOverrideMadeWhileTheProfileSwitchesLandsOnTheProfileItWasMadeFor() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        let custom = KeyChord(keyCode: KeyCode.k, modifiers: [.control, .option, .shift]) // unused by any profile
        async let override = s.service.setOverride(custom, for: .snapLeftHalf)
        async let switchProfile: Void = s.service.setProfile(.windowsFamiliar)
        _ = try await (override, switchProfile)
        // Whatever order they ran in, the stored override and the registered chords must agree.
        let config = s.store.current
        let active = config.effectiveBindings(for: config.activeProfile).filter { $0.feature == .snapping }
        #expect(Set(active.map(\.chord)) == s.backend.activeChords)
    }

    @Test func aReconcileThatArrivesMidPassStillAppliesItsChangeBeforeReturning() async {
        let s = await setup()
        async let first: Void = s.service.activate(.snapping)
        async let second: Void = s.service.activate(.windowSwitcher)
        _ = await (first, second)
        #expect(s.backend.activeChords == chords(of: .nativeMacPlus, features: [.snapping, .windowSwitcher]))
    }

    @Test func setOverrideReplacesActiveChordAndPersists() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        let custom = KeyChord(keyCode: KeyCode.h, modifiers: [.control, .option])
        let result = try await s.service.setOverride(custom, for: .snapLeftHalf)
        #expect(result == .registered)
        #expect(s.backend.activeChords.contains(custom))
        #expect(!s.backend.activeChords.contains(KeyChord(keyCode: KeyCode.leftArrow, modifiers: [.control, .option])))
        let statuses = await s.service.statuses()
        let leftStatus = statuses.first { $0.binding.id == .snapLeftHalf }
        #expect(leftStatus?.isCustom == true)
        #expect(leftStatus?.binding.chord == custom)
        #expect(s.store.current.overrides[.nativeMacPlus]?[.snapLeftHalf] == custom)
    }

    @Test func setOverrideWithConflictRejectsAndKeepsPreviousChord() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        let rightChord = KeyChord(keyCode: KeyCode.rightArrow, modifiers: [.control, .option])
        let result = try await s.service.setOverride(rightChord, for: .snapLeftHalf)
        #expect(result == .conflict(with: .snapRightHalf))
        let leftChord = KeyChord(keyCode: KeyCode.leftArrow, modifiers: [.control, .option])
        #expect(s.backend.activeChords.contains(leftChord))
        #expect(s.store.current.overrides[.nativeMacPlus]?[.snapLeftHalf] == nil)
    }

    @Test func setOverrideWithReservedOrInvalidRejectsAndKeepsPreviousChord() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        let reserved = KeyChord(keyCode: KeyCode.escape, modifiers: [.command, .option])
        let resResult = try await s.service.setOverride(reserved, for: .snapLeftHalf)
        #expect(resResult == .reserved)

        let invalid = KeyChord(keyCode: KeyCode.h, modifiers: [])
        let invResult = try await s.service.setOverride(invalid, for: .snapLeftHalf)
        #expect(invResult == .invalid)

        let leftChord = KeyChord(keyCode: KeyCode.leftArrow, modifiers: [.control, .option])
        #expect(s.backend.activeChords.contains(leftChord))
    }

    @Test func setOverrideWithSystemRejectedRejectsAndKeepsPreviousChord() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        let custom = KeyChord(keyCode: KeyCode.h, modifiers: [.control, .option])
        s.backend.rejectFromOS(custom)
        let result = try await s.service.setOverride(custom, for: .snapLeftHalf)
        #expect(result == .systemRejected)
        let leftChord = KeyChord(keyCode: KeyCode.leftArrow, modifiers: [.control, .option])
        #expect(s.backend.activeChords.contains(leftChord))
    }

    @Test func clearOverrideRestoresProfileDefault() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        let custom = KeyChord(keyCode: KeyCode.h, modifiers: [.control, .option])
        _ = try await s.service.setOverride(custom, for: .snapLeftHalf)
        #expect(s.backend.activeChords.contains(custom))

        try await s.service.clearOverride(for: .snapLeftHalf)
        let leftChord = KeyChord(keyCode: KeyCode.leftArrow, modifiers: [.control, .option])
        #expect(s.backend.activeChords.contains(leftChord))
        #expect(!s.backend.activeChords.contains(custom))
        let statuses = await s.service.statuses()
        let leftStatus = statuses.first { $0.binding.id == .snapLeftHalf }
        #expect(leftStatus?.isCustom == false)
    }

    @Test func resetOverridesRestoresAllDefaults() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        let custom1 = KeyChord(keyCode: KeyCode.h, modifiers: [.control, .option])
        let custom2 = KeyChord(keyCode: KeyCode.l, modifiers: [.control, .option])
        _ = try await s.service.setOverride(custom1, for: .snapLeftHalf)
        _ = try await s.service.setOverride(custom2, for: .snapRightHalf)

        try await s.service.resetOverrides()
        let leftChord = KeyChord(keyCode: KeyCode.leftArrow, modifiers: [.control, .option])
        let rightChord = KeyChord(keyCode: KeyCode.rightArrow, modifiers: [.control, .option])
        #expect(s.backend.activeChords.contains(leftChord))
        #expect(s.backend.activeChords.contains(rightChord))
        #expect(s.store.current.overrides[.nativeMacPlus] == nil)
    }

    @Test func switchingProfilesPreservesEachProfileOverridesIndependently() async throws {
        let s = await setup()
        await s.service.activate(.snapping)
        let nativeCustom = KeyChord(keyCode: KeyCode.h, modifiers: [.control, .option])
        _ = try await s.service.setOverride(nativeCustom, for: .snapLeftHalf)

        try await s.service.setProfile(.windowsFamiliar)
        let winCustom = KeyChord(keyCode: KeyCode.h, modifiers: [.control, .command])
        _ = try await s.service.setOverride(winCustom, for: .snapLeftHalf)

        #expect(s.backend.activeChords.contains(winCustom))
        #expect(!s.backend.activeChords.contains(nativeCustom))

        try await s.service.setProfile(.nativeMacPlus)
        #expect(s.backend.activeChords.contains(nativeCustom))
        #expect(!s.backend.activeChords.contains(winCustom))
    }
}

/// Modules wired to real services with fake OS adapters, as the app wires them.
@Suite struct ProfileModuleTests {
    struct Setup {
        let f: WindowFixture
        let hotkeys: FakeHotKeyBackend
        let modifiers: FakeModifierBackend
        let mutator: FakeWindowMutator
        let profile: ProfileService
        let shortcuts: ShortcutService
        let snapping: SnappingModule
        let switcher: SwitcherModule
        let presenter: FakeSwitcherPresenter
    }

    private func setup(windows: [RawWindow]? = nil) async -> Setup {
        let f = await WindowFixture()
        f.source.setApps([AppInfo(pid: 100, bundleID: "com.example.a")])
        let list = windows ?? [RawWindow.fixture(pid: 100, serial: 1, title: "A"), RawWindow.fixture(pid: 100, serial: 2, title: "B")]
        f.source.setWindows(100, list)
        f.source.setFocused(list.first?.token)

        let hotkeys = FakeHotKeyBackend()
        let shortcuts = ShortcutService(backend: hotkeys)
        let modifiers = FakeModifierBackend()
        modifiers.setHeld([.option])
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(
            registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator
        )
        let profile = ProfileService(shortcuts: shortcuts, store: InMemoryProfileStore())
        await profile.load()
        let presenter = FakeSwitcherPresenter()
        let controller = SwitcherController(
            shortcuts: shortcuts, input: InputEventService(backend: modifiers), registry: f.registry,
            actions: actions, presenter: presenter
        )
        return Setup(
            f: f, hotkeys: hotkeys, modifiers: modifiers, mutator: mutator, profile: profile, shortcuts: shortcuts,
            snapping: SnappingModule(shortcuts: shortcuts, registry: f.registry, actions: actions, profile: profile),
            switcher: SwitcherModule(controller: controller, profile: profile), presenter: presenter
        )
    }

    private func chord(_ id: BindingID, _ profile: ProfileID = .nativeMacPlus) -> KeyChord {
        ProfileCatalog.bindings(for: profile).first { $0.id == id }!.chord
    }

    private func setFrameCalls(_ s: Setup) -> [CGRect] {
        s.mutator.calls.compactMap { if case .setFrame(let frame, _) = $0 { frame } else { nil } }
    }

    @Test func moduleIdsMatchTheirFeatures() async {
        let s = await setup()
        #expect(s.snapping.id == .snapping)
        #expect(s.switcher.id == .windowSwitcher)
    }

    @Test func snapChordSnapsTheFrontmostWindow() async throws {
        let s = await setup()
        try await s.snapping.start()
        s.hotkeys.press(chord(.snapLeftHalf))
        _ = await waitUntil { !s.mutator.calls.isEmpty }
        // Display 1 in the fixture: visible frame y 25..900, 1440 wide, scale 2.
        #expect(setFrameCalls(s) == [CGRect(x: 0, y: 25, width: 720, height: 875)])
        await s.snapping.stop()
    }

    @Test func snapThenRestoreReturnsTheOriginalFrameThroughChords() async throws {
        let s = await setup()
        try await s.snapping.start()
        s.hotkeys.press(chord(.snapMaximize))
        _ = await waitUntil { s.mutator.calls.count == 1 }
        s.hotkeys.press(chord(.snapRestore))
        _ = await waitUntil { s.mutator.calls.count == 2 }
        #expect(setFrameCalls(s).last == CGRect(x: 100, y: 100, width: 800, height: 600))
        await s.snapping.stop()
    }

    /// AC-12 end to end (fake OS): after applying Windows Familiar only its chord snaps.
    @Test func AC12_afterSwitchingProfileOnlyTheNewChordActs() async throws {
        let s = await setup()
        try await s.snapping.start()
        try await s.profile.setProfile(.windowsFamiliar)

        s.hotkeys.press(chord(.snapLeftHalf, .nativeMacPlus)) // no longer registered
        try? await Task.sleep(for: .milliseconds(60))
        #expect(s.mutator.calls.isEmpty)

        s.hotkeys.press(chord(.snapLeftHalf, .windowsFamiliar))
        _ = await waitUntil { !s.mutator.calls.isEmpty }
        #expect(setFrameCalls(s).count == 1)
        await s.snapping.stop()
    }

    @Test func minimizedOnlyWindowsAreNotSnapped() async throws {
        let s = await setup(windows: [RawWindow.fixture(pid: 100, serial: 1, minimized: true)])
        try await s.snapping.start()
        s.hotkeys.press(chord(.snapLeftHalf))
        try? await Task.sleep(for: .milliseconds(80))
        #expect(s.mutator.calls.isEmpty)
        await s.snapping.stop()
    }

    @Test func snappingWithNoWindowsDoesNothing() async throws {
        let s = await setup(windows: [])
        try await s.snapping.start()
        s.hotkeys.press(chord(.snapLeftHalf))
        try? await Task.sleep(for: .milliseconds(80))
        #expect(s.mutator.calls.isEmpty)
        await s.snapping.stop()
    }

    /// AC-17 (automated part): stopping a module releases its chords and its window-tracking lease.
    @Test func AC17_stoppingSnappingReleasesChordsAndListeners() async throws {
        let s = await setup()
        try await s.snapping.start()
        #expect(s.hotkeys.activeCount == 19)
        #expect(s.f.source.activeSubscriptions == 1)
        await s.snapping.stop()
        #expect(s.hotkeys.activeCount == 0)
        #expect(s.f.source.activeSubscriptions == 0)
        // A second stop and a start-stop cycle are harmless.
        await s.snapping.stop()
        try await s.snapping.start()
        await s.snapping.stop()
        #expect(s.hotkeys.activeCount == 0)
        #expect(s.f.source.activeSubscriptions == 0)
    }

    @Test func startingSnappingTwiceDoesNotDoubleRegister() async throws {
        let s = await setup()
        try await s.snapping.start()
        try await s.snapping.start()
        #expect(s.hotkeys.activeCount == 19)
        #expect(s.f.source.activeSubscriptions == 1)
        await s.snapping.stop()
    }

    @Test func switcherModuleRegistersItsChordsAndOpensTheSwitcher() async throws {
        let s = await setup()
        try await s.switcher.start()
        #expect(s.hotkeys.activeChords == chords(of: .nativeMacPlus, features: [.windowSwitcher]))
        s.modifiers.setHeld([.control, .option])
        s.hotkeys.press(chord(.switcherNext))
        _ = await waitUntil { await s.presenter.isVisible }
        #expect(await s.presenter.shown.first?.selected?.title == "B")
        await s.switcher.stop()
        #expect(s.hotkeys.activeCount == 0)
        #expect(!s.modifiers.isRunning)
        #expect(await !s.presenter.isVisible)
        #expect(s.f.source.activeSubscriptions == 0)
    }

    @Test func bothModulesShareTheProfileWithoutChordCollisions() async throws {
        let s = await setup()
        try await s.snapping.start()
        try await s.switcher.start()
        #expect(s.hotkeys.activeChords == chords(of: .nativeMacPlus))
        #expect(await s.profile.statuses().filter { $0.binding.feature != .clipboardHistory && $0.binding.feature != .menuBarDeclutter }.allSatisfy { $0.state == .registered })
        await s.switcher.stop()
        await s.snapping.stop()
    }

    /// AC-17 through the real `ModuleManager`: disabling a module removes its hooks; settings persist.
    @Test func AC17_moduleManagerDisablingRemovesHooks() async throws {
        let s = await setup()
        let settings = InMemorySettingsStore(.defaults)
        let manager = ModuleManager(modules: [s.snapping, s.switcher], store: settings, permissions: s.f.permissions)
        await manager.bootstrap()
        #expect(s.hotkeys.activeChords == chords(of: .nativeMacPlus))

        try await manager.setEnabled(.snapping, false)
        #expect(s.hotkeys.activeChords == chords(of: .nativeMacPlus, features: [.windowSwitcher]))
        try await manager.setEnabled(.windowSwitcher, false)
        #expect(s.hotkeys.activeCount == 0)
        #expect(s.f.source.activeSubscriptions == 0)
        #expect(!s.modifiers.isRunning)
        #expect(!settings.current.enabledModules.contains(.snapping))

        try await manager.setEnabled(.snapping, true)
        #expect(s.hotkeys.activeChords == chords(of: .nativeMacPlus, features: [.snapping]))
        await manager.shutdown()
        #expect(s.hotkeys.activeCount == 0)
    }

    /// AC-03 support: revoking Accessibility stops both modules and frees their chords.
    @Test func AC03_revokingAccessibilityReleasesChords() async throws {
        let s = await setup()
        let manager = ModuleManager(
            modules: [s.snapping, s.switcher], store: InMemorySettingsStore(.defaults), permissions: s.f.permissions
        )
        await manager.bootstrap()
        #expect(s.hotkeys.activeCount == 21)
        s.f.checker.revoke(.accessibility)
        _ = await s.f.permissions.refresh()
        _ = await waitUntil { s.hotkeys.activeCount == 0 }
        #expect(s.hotkeys.activeCount == 0)
        await manager.shutdown()
    }
}

// MARK: - Switcher shortcuts: Native default, next/previous pairing, modifier rule

@Suite struct SwitcherShortcutRuleTests {
    @Test func nativeMacPlusSwitchesWithControlBacktickAndWindowsFamiliarKeepsAltTab() {
        let native = ProfileCatalog.bindings(for: .nativeMacPlus)
        #expect(native.first { $0.id == .switcherNext }?.chord.displayString == "⌃`")
        #expect(native.first { $0.id == .switcherPrevious }?.chord.displayString == "⌃⇧`")
        let familiar = ProfileCatalog.bindings(for: .windowsFamiliar)
        #expect(familiar.first { $0.id == .switcherNext }?.chord.displayString == "⌥⇥")
        #expect(familiar.first { $0.id == .switcherPrevious }?.chord.displayString == "⌥⇧⇥")
    }

    @Test func recordingNextAlsoSetsPreviousToTheSameKeysWithShift() async throws {
        let s = await setup()
        await s.service.activate(.windowSwitcher)
        let next = KeyChord(keyCode: KeyCode.grave, modifiers: [.option])
        #expect(try await s.service.setOverride(next, for: .switcherNext) == .registered)
        let config = s.store.current
        let statuses = await s.service.statuses()
        #expect(statuses.first { $0.binding.id == .switcherNext }?.binding.chord == next)
        #expect(statuses.first { $0.binding.id == .switcherPrevious }?.binding.chord
            == KeyChord(keyCode: KeyCode.grave, modifiers: [.option, .shift]))
        #expect(config.overrides[.nativeMacPlus]?[.switcherPrevious]?.modifiers.contains(.shift) == true)
    }

    @Test func recordingPreviousAlsoSetsNextToTheSameKeysWithoutShift() async throws {
        let s = await setup()
        await s.service.activate(.windowSwitcher)
        let previous = KeyChord(keyCode: KeyCode.grave, modifiers: [.control, .shift])
        #expect(try await s.service.setOverride(previous, for: .switcherPrevious) == .registered)
        let statuses = await s.service.statuses()
        #expect(statuses.first { $0.binding.id == .switcherNext }?.binding.chord
            == KeyChord(keyCode: KeyCode.grave, modifiers: [.control]))
    }

    @Test func restoringEitherSwitcherChordRestoresBoth() async throws {
        let s = await setup()
        await s.service.activate(.windowSwitcher)
        _ = try await s.service.setOverride(KeyChord(keyCode: KeyCode.grave, modifiers: [.option]), for: .switcherNext)
        try await s.service.clearOverride(for: .switcherPrevious)
        let statuses = await s.service.statuses()
        #expect(statuses.first { $0.binding.id == .switcherNext }?.binding.chord.displayString == "⌃`")
        #expect(statuses.first { $0.binding.id == .switcherPrevious }?.binding.chord.displayString == "⌃⇧`")
        #expect(!statuses.contains { $0.binding.id.rawValue.hasPrefix("switcher") && $0.isCustom })
    }

    @Test func aSwitcherChordWithoutAnActionModifierIsRefused() async throws {
        let s = await setup()
        await s.service.activate(.windowSwitcher)
        // Shift alone would release-commit as soon as it is pressed, so it cannot start the switcher.
        let shiftOnly = KeyChord(keyCode: KeyCode.grave, modifiers: [.shift])
        #expect(try await s.service.setOverride(shiftOnly, for: .switcherNext) == .invalid)
        #expect(s.store.current.overrides[.nativeMacPlus]?[.switcherNext] == nil)
    }

    @Test func aSwitcherChordThatIsAlreadyASnapChordIsRefusedAndNothingChanges() async throws {
        let s = await setup()
        await s.service.activate(.windowSwitcher)
        await s.service.activate(.snapping)
        // ⌃⌥← is the Native snap-left chord, so it cannot also be the switcher's next chord.
        let clash = KeyChord(keyCode: KeyCode.leftArrow, modifiers: [.control, .option])
        let result = try await s.service.setOverride(clash, for: .switcherNext)
        #expect(result == .conflict(with: .snapLeftHalf))
        let statuses = await s.service.statuses()
        #expect(statuses.first { $0.binding.id == .switcherNext }?.binding.chord.displayString == "⌃`")
        #expect(statuses.first { $0.binding.id == .switcherPrevious }?.binding.chord.displayString == "⌃⇧`")
        #expect(s.store.current.overrides[.nativeMacPlus]?[.switcherNext] == nil)
    }

    @Test func switcherPairedChordsAreRegisteredTogetherAndReleasedTogether() async throws {
        let s = await setup()
        await s.service.activate(.windowSwitcher)
        _ = try await s.service.setOverride(KeyChord(keyCode: KeyCode.grave, modifiers: [.option]), for: .switcherNext)
        #expect(s.backend.activeChords.contains(KeyChord(keyCode: KeyCode.grave, modifiers: [.option])))
        #expect(s.backend.activeChords.contains(KeyChord(keyCode: KeyCode.grave, modifiers: [.option, .shift])))
        #expect(!s.backend.activeChords.contains(KeyChord(keyCode: KeyCode.grave, modifiers: [.control])))
        await s.service.deactivate(.windowSwitcher)
        #expect(s.backend.activeCount == 0)
    }

    private func setup(_ config: ProfileConfig = .defaults) async -> (service: ProfileService, backend: FakeHotKeyBackend, store: InMemoryProfileStore) {
        let backend = FakeHotKeyBackend()
        let store = InMemoryProfileStore(config)
        let service = ProfileService(shortcuts: ShortcutService(backend: backend), store: store)
        await service.load()
        return (service, backend, store)
    }
}
