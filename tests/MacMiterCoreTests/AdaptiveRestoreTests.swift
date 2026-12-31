import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

@Suite struct AdaptiveRestoreTests {
    let savedDisplay = DisplayDescriptor.fixture(1, x: -1600, y: -200, w: 1600, h: 1100, scale: 2)
    let replacement = DisplayDescriptor.fixture(7, x: 80, y: -1400, w: 850, h: 1400, scale: 1)

    private func window(_ bundle: String, title: String = "Local title", display: DisplayDescriptor) -> WindowDescriptor {
        let area = display.visibleFrame
        let frame = CGRect(x: area.minX + area.width / 4, y: area.minY + area.height / 4,
                           width: area.width / 2, height: area.height / 2)
        return WindowDescriptor(id: WindowID(), bundleID: bundle, pid: 20, title: title, frame: frame, displayID: display.id,
                                isMinimized: false, capabilities: [.move, .resize, .focus])
    }

    @Test func missingDisplayRequiresExplicitMappingAndUsesNormalizedGeometry() throws {
        let saved = AdaptiveWorkspacePlan.capture(name: "Work", windows: [window("local.Editor", display: savedDisplay)],
                                                  displays: [savedDisplay], identities: [savedDisplay.id: "saved-monitor"])
        let slot = try #require(saved.displaySlots?.first)
        #expect(saved.frames.first?.title == nil)
        let now = window("local.Editor", display: replacement)
        #expect(AdaptiveWorkspacePlan.preview(saved, windows: [now], displays: [replacement], identities: [:]).moves.isEmpty)
        let result = AdaptiveWorkspacePlan.preview(saved, windows: [now], displays: [replacement], identities: [:],
                                                   displayChoices: [slot.id: .display(replacement.id)])
        let move = try #require(result.moves.first)
        #expect(move.id == now.id)
        #expect(move.display == replacement)
        #expect(replacement.visibleFrame.contains(move.target))
        #expect(abs(move.target.width - replacement.visibleFrame.width / 2) <= 1)
        #expect(abs(move.target.height - replacement.visibleFrame.height / 2) <= 1)
    }

    @Test func duplicateDisplayIdentitiesNeverAutomaticallyChooseBetweenMonitors() throws {
        let saved = AdaptiveWorkspacePlan.capture(name: "Work", windows: [window("local.Editor", display: savedDisplay)],
                                                  displays: [savedDisplay], identities: [savedDisplay.id: "same"])
        let other = DisplayDescriptor.fixture(8)
        let now = window("local.Editor", display: replacement)
        let ambiguous = AdaptiveWorkspacePlan.preview(saved, windows: [now], displays: [replacement, other],
                                                       identities: [replacement.id: "same", other.id: "same"])
        #expect(ambiguous.moves.isEmpty)
        let unique = AdaptiveWorkspacePlan.preview(saved, windows: [now], displays: [replacement, other],
                                                    identities: [replacement.id: "same", other.id: "other"])
        #expect(unique.moves.first?.display == replacement)
    }

    @Test func sameAppWindowsRequireExplicitOneToOneSelection() {
        let a = window("local.Editor", title: "A", display: savedDisplay)
        let b = window("local.Editor", title: "B", display: savedDisplay)
        let saved = AdaptiveWorkspacePlan.capture(name: "Work", windows: [a, b], displays: [savedDisplay],
                                                  identities: [savedDisplay.id: "same"])
        let options = [savedDisplay.id: "same"]
        #expect(AdaptiveWorkspacePlan.preview(saved, windows: [a, b], displays: [savedDisplay], identities: options).moves.isEmpty)
        let chosen = AdaptiveWorkspacePlan.preview(saved, windows: [a, b], displays: [savedDisplay], identities: options,
                                                   windowChoices: [0: a.id, 1: b.id])
        #expect(chosen.moves.map(\.id) == [a.id, b.id])
        let duplicate = AdaptiveWorkspacePlan.preview(saved, windows: [a, b], displays: [savedDisplay], identities: options,
                                                      windowChoices: [0: a.id, 1: a.id])
        #expect(duplicate.moves.isEmpty)
    }

    @Test func v1RemainsLegacyAndBackupIsPreservedWhenSavingV2() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("layouts.json")
        let store = FileWorkspaceLayoutStore(fileURL: file)
        let old = WorkspaceLayout(name: "Legacy", frames: [SavedWindowFrame(bundleID: "local.Editor", title: "Legacy Title", frame: .zero, displayID: 1)])
        try store.save([old])
        let original = try Data(contentsOf: file)
        let saved = AdaptiveWorkspacePlan.capture(name: "Adaptive", windows: [window("local.Editor", display: savedDisplay)],
                                                  displays: [savedDisplay], identities: [:])
        try store.save([old, saved])
        #expect(try store.load() == [old, saved])
        #expect(try Data(contentsOf: file.appendingPathExtension("v1-backup")) == original)
        #expect(old.displaySlots == nil)
    }

    @Test func unplugAfterPreviewPreventsAllWindowWrites() async throws {
        let f = await WindowFixture()
        let screen = try #require(await f.displays.snapshot().first)
        let provider = FakeDisplayProvider([screen])
        let live = DisplayRegistry(provider: provider)
        await live.start()
        f.source.setApps([AppInfo(pid: 100, bundleID: "local.Editor")])
        f.source.setWindows(100, [.fixture(pid: 100, serial: 1)])
        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: live, permissions: f.permissions, mutator: mutator)
        let batch = VerifiedWindowPlacement(registry: f.registry, displays: live, permissions: f.permissions, actions: actions)
        let service = WorkspaceLayoutService(registry: f.registry, actions: actions, store: InMemoryWorkspaceLayoutStore(),
                                             displays: live, batch: batch, displayIdentity: { _ in "display" })
        try await service.start()
        try await service.captureAdaptiveLayout(name: "Work", includeTitles: false)
        let saved = try #require(await service.layouts().first)
        let preview = try #require(await service.preview(saved.id))
        #expect(preview.moves.count == 1)
        provider.set([])
        await live.refresh()
        #expect(await service.apply(preview) == nil)
        #expect(mutator.calls.isEmpty)
        await service.stop()
        await live.stop()
        await f.displays.stop()
    }

}
