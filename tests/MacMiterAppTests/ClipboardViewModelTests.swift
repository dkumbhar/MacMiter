import AppKit
import Foundation
import MacMiterCore
import Testing
@testable import MacMiterApp

/// An in-memory pasteboard, so tests never touch the user's general pasteboard.
private final class MemoryPasteboard: PasteboardProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var text: String?
    var changeCount: Int { lock.withLock { count } }
    var types: [NSPasteboard.PasteboardType]? { [.string] }
    func copy(_ value: String) { lock.withLock { text = value; count += 1 } }
    func string(forType type: NSPasteboard.PasteboardType) -> String? { lock.withLock { text } }
    func clearContents() { lock.withLock { text = nil; count += 1 } }
    func setString(_ string: String, forType type: NSPasteboard.PasteboardType) { lock.withLock { text = string; count += 1 } }
    func declareTypes(_ types: [NSPasteboard.PasteboardType]) {}
}

@Suite @MainActor struct ClipboardViewModelTests {
    private func makeModel(_ entries: [String]) async -> (ClipboardViewModel, ClipboardHistoryService) {
        let pasteboard = MemoryPasteboard()
        let service = ClipboardHistoryService(pasteboard: pasteboard)
        for entry in entries {
            pasteboard.copy(entry)
            await service.pollPasteboard()
        }
        let model = ClipboardViewModel(service: service)
        await model.refresh()
        return (model, service)
    }

    private func settle(_ model: ClipboardViewModel, until condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func typingSettlesOnTheResultsForTheLastQuery() async {
        let (model, _) = await makeModel(["alpha one", "beta two", "alpha three", "gamma"])
        for prefix in ["a", "al", "alp", "alph", "alpha t"] { model.searchQuery = prefix }
        await settle(model) { model.items.map(\.text) == ["alpha three"] }
        #expect(model.items.map(\.text) == ["alpha three"])
    }

    @Test func clearingTheQueryShowsTheWholeHistoryNewestFirst() async {
        let (model, _) = await makeModel(["first", "second", "third"])
        model.searchQuery = "sec"
        await settle(model) { model.items.count == 1 }
        model.searchQuery = ""
        await settle(model) { model.items.count == 3 }
        #expect(model.items.map(\.text) == ["third", "second", "first"])
    }

    @Test func selectionWrapsAndIsClampedWhenResultsShrink() async {
        let (model, _) = await makeModel(["one", "two", "three"])
        model.selectPrevious()
        #expect(model.selectedIndex == 2)
        model.selectNext()
        #expect(model.selectedIndex == 0)
        model.selectPrevious()
        model.searchQuery = "one"
        await settle(model) { model.items.count == 1 }
        #expect(model.selectedIndex == 0)
    }

    @Test func navigatingAnEmptyListIsSafe() async {
        let (model, _) = await makeModel([])
        model.selectNext()
        model.selectPrevious()
        #expect(model.selectedIndex == 0)
        var dismissed = false
        model.pasteSelected { dismissed = true }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(!dismissed)
    }
}
