import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

@Suite struct KeyboardZoneTests {
    let display = DisplayDescriptor.fixture(7, x: -1600, y: -100, w: 1600, h: 1000, scale: 2)

    private func makeWindow(_ displayID: DisplayID = 7, minimized: Bool = false) -> WindowDescriptor {
        WindowDescriptor(id: WindowID(), bundleID: nil, pid: 20, title: nil,
                         frame: CGRect(x: -1400, y: 50, width: 700, height: 500), displayID: displayID,
                         isMinimized: minimized, capabilities: [.focus, .move, .resize])
    }

    @Test func zoneFramesRespectTargetDisplayAndMarginsWithoutDragSnapping() throws {
        let layout = CustomSnapLayout.twoColumnsEqual
        let settings = SnapSettings(outerMargin: 12, innerGap: 14, edgeSnappingEnabled: false)
        let plan = try #require(KeyboardZonePlan.make(window: makeWindow(), display: display, layout: layout, settings: settings))
        #expect(plan.choices.map(\.zone.id) == layout.zones.map(\.id))
        #expect(plan.choices.map(\.number) == [1, 2])
        #expect(plan.choices.allSatisfy { display.visibleFrame.contains($0.frame) })
        #expect(plan.choices[1].frame.minX - plan.choices[0].frame.maxX == 14)
        #expect(plan.choices[0].frame.minX == display.visibleFrame.minX + 12)
    }

    @Test func filtersInvalidZonesAndExtraChoicesDoNotReceiveDigits() throws {
        let invalid = CustomSnapZone(name: "Outside", normalizedRect: CGRect(x: 1, y: 1, width: 1, height: 1))
        let valid = (0..<10).map { index in
            CustomSnapZone(name: "Zone \(index)", normalizedRect: CGRect(x: Double(index) / 10, y: 0, width: 0.1, height: 1))
        }
        let layout = CustomSnapLayout(name: "Custom", zones: [invalid] + valid + [valid[0]])
        let plan = try #require(KeyboardZonePlan.make(window: makeWindow(), display: display, layout: layout, settings: .defaults))
        #expect(plan.choices.map(\.zone.id) == valid.map(\.id))
        #expect(plan.choices.last?.number == nil)
        #expect(plan.choices.dropLast().compactMap(\.number) == Array(1...9))
    }

    @Test func refusesToUseMissingDisplayOrStaleLayoutOrWindow() throws {
        let current = makeWindow()
        let layout = CustomSnapLayout.fourQuarters
        let plan = try #require(KeyboardZonePlan.make(window: current, display: display, layout: layout, settings: .defaults))
        #expect(plan.matches(window: current, display: display, layout: layout, settings: .defaults))
        #expect(!plan.matches(window: nil, display: display, layout: layout, settings: .defaults))
        #expect(!plan.matches(window: current, display: nil, layout: layout, settings: .defaults))
        #expect(!plan.matches(window: current, display: display, layout: .twoColumnsEqual, settings: .defaults))
        #expect(!plan.matches(window: current, display: display, layout: layout, settings: SnapSettings(innerGap: 16)))
        #expect(KeyboardZonePlan.make(window: makeWindow(minimized: true), display: display, layout: layout, settings: .defaults) == nil)
    }
}
