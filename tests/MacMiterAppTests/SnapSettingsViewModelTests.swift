import Foundation
import MacMiterCore
import Testing
@testable import MacMiterApp

private struct SaveFailure: Error {}

private final class FailingSettingsStore: SnapSettingsStore, @unchecked Sendable {
    var failSaves: Bool
    private(set) var saved: SnapSettings?
    init(failSaves: Bool) { self.failSaves = failSaves }
    func load() throws -> SnapSettings { saved ?? .defaults }
    func save(_ settings: SnapSettings) throws {
        if failSaves { throw SaveFailure() }
        saved = settings
    }
}

private final class FailingLayoutStore: CustomSnapLayoutStore, @unchecked Sendable {
    var failSaves: Bool
    private(set) var saved: CustomSnapLayoutSnapshot?
    init(failSaves: Bool) { self.failSaves = failSaves }
    func load() throws -> CustomSnapLayoutSnapshot { saved ?? .defaults }
    func save(_ snapshot: CustomSnapLayoutSnapshot) throws {
        if failSaves { throw SaveFailure() }
        saved = snapshot
    }
}

@Suite @MainActor struct SnapSettingsViewModelTests {
    private func makeModel(failSettings: Bool = false, failLayouts: Bool = false)
        -> (SnapSettingsViewModel, FailingSettingsStore, FailingLayoutStore) {
        let settings = FailingSettingsStore(failSaves: failSettings)
        let layouts = FailingLayoutStore(failSaves: failLayouts)
        return (SnapSettingsViewModel(settingsStore: settings, layoutStore: layouts), settings, layouts)
    }

    private var custom: CustomSnapLayout {
        CustomSnapLayout(name: "Mine", zones: [CustomSnapZone(name: "All", normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1))])
    }

    @Test func aSuccessfulSliderChangeIsPersistedWithoutAnErrorMessage() async {
        let (model, settings, _) = makeModel()
        await model.setOuterMargin(12)
        #expect(model.settings.outerMargin == 12)
        #expect(settings.saved?.outerMargin == 12)
        #expect(model.statusMessage == nil)
    }

    @Test func aFailedSettingsSaveIsReportedAndTheValueStaysOnScreen() async {
        let (model, settings, _) = makeModel(failSettings: true)
        await model.setInnerGap(8)
        #expect(model.settings.innerGap == 8)
        #expect(settings.saved == nil)
        #expect(model.statusMessage?.contains("Couldn’t save") == true)
    }

    @Test func savingALayoutReportsSuccessOnlyWhenTheWriteSucceeds() async {
        let (ok, _, okLayouts) = makeModel()
        await ok.saveCustomLayout(custom)
        #expect(ok.statusMessage == "Saved layout \"Mine\".")
        #expect(okLayouts.saved?.layouts.contains { $0.name == "Mine" } == true)

        let (bad, _, _) = makeModel(failLayouts: true)
        await bad.saveCustomLayout(custom)
        #expect(bad.statusMessage?.contains("Couldn’t save layout") == true)
        #expect(bad.statusMessage?.contains("Saved layout") == false)
    }

    @Test func activatingALayoutDoesNotClaimSuccessWhenEitherWriteFails() async {
        let layout = custom
        let (settingsFails, _, _) = makeModel(failSettings: true)
        await settingsFails.saveCustomLayout(layout)
        await settingsFails.setActiveCustomLayout(layout.id)
        #expect(settingsFails.statusMessage?.contains("Couldn’t save") == true)
        #expect(settingsFails.statusMessage?.contains("Activated") == false)

        let (layoutsFail, _, store) = makeModel(failLayouts: true)
        await layoutsFail.saveCustomLayout(layout)
        store.failSaves = true
        await layoutsFail.setActiveCustomLayout(layout.id)
        #expect(layoutsFail.statusMessage?.contains("Couldn’t save") == true)

        let (ok, _, _) = makeModel()
        await ok.saveCustomLayout(layout)
        await ok.setActiveCustomLayout(layout.id)
        #expect(ok.statusMessage == "Activated custom layout \"Mine\".")
        await ok.setActiveCustomLayout(nil)
        #expect(ok.statusMessage == "Custom layout disabled; using standard edge snapping.")
    }

    @Test func deletingAFailedSaveSaysSoAndASuccessfulOneConfirms() async {
        let layout = custom
        let (ok, _, _) = makeModel()
        await ok.saveCustomLayout(layout)
        await ok.deleteCustomLayout(id: layout.id)
        #expect(ok.statusMessage == "Deleted layout \"Mine\".")

        let (bad, _, store) = makeModel()
        await bad.saveCustomLayout(layout)
        store.failSaves = true
        await bad.deleteCustomLayout(id: layout.id)
        #expect(bad.statusMessage?.contains("Couldn’t save the deletion") == true)
    }

    @Test func aSliderDragSavesOnlyTheFinalValue() async {
        let settings = CountingSettingsStore()
        let model = SnapSettingsViewModel(settingsStore: settings, layoutStore: FailingLayoutStore(failSaves: false),
                                          saveDelay: .milliseconds(30))
        for value in stride(from: 0.0, through: 40.0, by: 2.0) { model.adjust { $0.outerMargin = value } }
        #expect(model.settings.outerMargin == 40, "the screen shows the latest value at once")
        for _ in 0..<100 where model.hasPendingSave { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(settings.saveCount == 1)
        #expect(settings.lastSaved?.outerMargin == 40)
    }

    @Test func closingSettingsFlushesAPendingSlider() async {
        let settings = CountingSettingsStore()
        let model = SnapSettingsViewModel(settingsStore: settings, layoutStore: FailingLayoutStore(failSaves: false),
                                          saveDelay: .seconds(60))
        model.adjust { $0.innerGap = 6 }
        #expect(settings.saveCount == 0)
        await model.flushPendingSave()
        #expect(settings.saveCount == 1)
        #expect(settings.lastSaved?.innerGap == 6)
        #expect(!model.hasPendingSave)
        await model.flushPendingSave()
        #expect(settings.saveCount == 1, "nothing pending means nothing more to write")
    }
}

private final class CountingSettingsStore: SnapSettingsStore, @unchecked Sendable {
    private(set) var saveCount = 0
    private(set) var lastSaved: SnapSettings?
    func load() throws -> SnapSettings { lastSaved ?? .defaults }
    func save(_ settings: SnapSettings) throws { saveCount += 1; lastSaved = settings }
}

