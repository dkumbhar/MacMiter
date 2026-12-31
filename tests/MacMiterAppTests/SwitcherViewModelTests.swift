import AppKit
import CoreGraphics
import MacMiterCore
import Testing
@testable import MacMiterApp

@Suite @MainActor struct SwitcherViewModelTests {
    private func window(_ title: String?, minimized: Bool = false, pid: pid_t = 4242) -> WindowDescriptor {
        WindowDescriptor(id: WindowID(), bundleID: nil, pid: pid, title: title, frame: .zero, displayID: 1,
                         isMinimized: minimized, capabilities: [.focus])
    }

    @Test func itemsFollowTheVisibleWindowsAndSelectionOfTheState() {
        let all = [window("One"), window("Two"), window("Three")]
        let model = SwitcherViewModel()
        model.apply(SwitcherState(windows: all))
        #expect(model.items.map(\.id) == all.map(\.id))
        #expect(model.selectedID == all[1].id)

        var filtered = SwitcherState(windows: all)
        filtered.setFilter("Thr")
        model.apply(filtered)
        #expect(model.items.map(\.id) == [all[2].id])
        #expect(model.selectedID == all[2].id)
    }

    @Test func accessibilityLabelNamesTitleAppAndMinimizedState() {
        let item = SwitcherViewModel.Item(id: WindowID(), title: "Report", appName: "Pages", icon: nil, isMinimized: true, thumbnail: nil)
        #expect(SwitcherViewModel.accessibilityLabel(item) == "Report, Pages, minimized")
        let visible = SwitcherViewModel.Item(id: WindowID(), title: "Report", appName: "Pages", icon: nil, isMinimized: false, thumbnail: nil)
        #expect(SwitcherViewModel.accessibilityLabel(visible) == "Report, Pages")
    }

    @Test func selectedLabelTracksTheSelectionForVoiceOver() {
        let all = [window("A"), window("B")]
        let model = SwitcherViewModel()
        model.apply(SwitcherState(windows: all))
        #expect(model.selectedLabel?.hasPrefix("B") == true)
        var state = SwitcherState(windows: all)
        state.advance(forward: true)
        model.apply(state)
        #expect(model.selectedLabel?.hasPrefix("A") == true)
    }

    @Test func untitledWindowsFallBackToTheAppName() {
        let model = SwitcherViewModel()
        model.apply(SwitcherState(windows: [window(nil), window("")]))
        #expect(model.items.allSatisfy { !$0.title.isEmpty && $0.title == $0.appName })
    }

    @Test func preferredSizeGrowsToTheLimitThenScrolls() {
        let model = SwitcherViewModel()
        model.apply(SwitcherState(windows: [window("A")]))
        let one = model.preferredSize
        model.apply(SwitcherState(windows: (0..<40).map { window("W\($0)") }))
        let many = model.preferredSize
        #expect(many.width == CGFloat(SwitcherViewModel.maxColumns) * SwitcherViewModel.columnWidth + 32)
        #expect(many.height == CGFloat(SwitcherViewModel.maxRows) * SwitcherViewModel.rowHeight + 32)
        #expect(many.width > one.width && many.height > one.height)
    }

    @Test func resetClearsItemsSelectionAndThumbnails() {
        let model = SwitcherViewModel()
        model.apply(SwitcherState(windows: [window("A"), window("B")]))
        model.reset()
        #expect(model.items.isEmpty)
        #expect(model.selectedID == nil)
        #expect(model.selectedLabel == nil)
    }

    @Test func previewForAWindowNoLongerShownIsIgnored() {
        let model = SwitcherViewModel()
        model.apply(SwitcherState(windows: [window("A")]))
        model.setPreview(.fallback(.permissionDenied), for: WindowID())
        #expect(model.items.allSatisfy { $0.thumbnail == nil })
    }
}
