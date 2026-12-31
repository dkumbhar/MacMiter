import Testing
@testable import MacMiterCore

@Suite struct WindowSearchTests {
    let recent = WindowSearchCandidate(id: WindowID(), appName: "Terminal", title: "Open résumé.md", isMinimized: false)
    let exact = WindowSearchCandidate(id: WindowID(), appName: "Pages", title: "Résumé", isMinimized: false)
    let prefix = WindowSearchCandidate(id: WindowID(), appName: "Safari", title: "Resume Resources", isMinimized: false)
    let untitled = WindowSearchCandidate(id: WindowID(), appName: "Notes", title: nil, isMinimized: true)

    @Test func ranksExactAndPrefixAboveSubstringIgnoringAccentsAndCase() {
        var picker = WindowSearchState()
        picker.replaceCandidates([recent, exact, prefix])
        picker.updateQuery("  RESUME  ")
        #expect(picker.results.map(\.id) == [exact.id, prefix.id, recent.id])
        #expect(picker.selectedID == exact.id)
    }

    @Test func tokenSearchCanMatchAcrossAppAndTitleAndDoesNotRequireATitle() {
        var picker = WindowSearchState()
        picker.replaceCandidates([recent, exact, prefix, untitled])
        picker.updateQuery("resume terminal")
        #expect(picker.results == [recent])
        picker.updateQuery("notes")
        #expect(picker.results == [untitled])
        picker.updateQuery("unmatched")
        #expect(picker.results.isEmpty)
        #expect(picker.selectedID == nil)
    }

    @Test func blankSearchAndEqualRanksPreserveRecencyOrder() {
        var picker = WindowSearchState()
        let second = WindowSearchCandidate(id: WindowID(), appName: recent.appName, title: recent.title, isMinimized: false)
        picker.replaceCandidates([second, recent, exact])
        picker.updateQuery("  \t ")
        #expect(picker.results == [second, recent, exact])
        picker.updateQuery("terminal")
        #expect(picker.results == [second, recent])
        picker.moveSelection(forward: false)
        #expect(picker.selectedID == recent.id)
        picker.moveSelection(forward: true)
        #expect(picker.selectedID == second.id)
    }

    @Test func refreshKeepsSelectionByIdentityUntilThatWindowCloses() {
        var picker = WindowSearchState()
        picker.replaceCandidates([recent, prefix, exact])
        picker.moveSelection(forward: true)
        #expect(picker.selectedID == prefix.id)
        picker.replaceCandidates([prefix, exact, recent])
        #expect(picker.selectedID == prefix.id)
        picker.replaceCandidates([exact, recent])
        #expect(picker.selectedID == exact.id)
        picker.replaceCandidates([])
        #expect(picker.selectedID == nil)
    }

    @Test func matchedWindowFocusUsesTheRegistryIDWithoutScreenRecording() async throws {
        let f = await WindowFixture()
        let app = AppInfo(pid: 100, bundleID: "com.example.editor")
        let matching = RawWindow.fixture(pid: 100, serial: 1, title: "Meeting Notes")
        let another = RawWindow.fixture(pid: 100, serial: 2, title: "Private Draft")
        f.source.setApps([app])
        f.source.setWindows(app.pid, [matching, another])
        await f.registry.retain()

        let mutator = FakeWindowMutator()
        let actions = WindowActionService(registry: f.registry, displays: f.displays, permissions: f.permissions, mutator: mutator)
        var picker = WindowSearchState()
        picker.replaceCandidates(await f.registry.snapshot().map {
            WindowSearchCandidate(id: $0.id, appName: "Editor", title: $0.title, isMinimized: $0.isMinimized)
        })
        picker.updateQuery("meeting editor")
        let selection = try #require(picker.selectedID)
        #expect(await f.permissions.status(for: .screenRecording) == .notGranted)
        #expect(await actions.perform(.focus, on: selection) == .success)
        #expect(mutator.calls == [.focus(matching.token)])

        f.source.setWindows(app.pid, [another])
        await f.registry.refresh(pid: app.pid)
        #expect(await actions.perform(.focus, on: selection) == .staleWindow)
        #expect(mutator.calls == [.focus(matching.token)])
        await f.registry.release()
        await f.displays.stop()
    }

}
