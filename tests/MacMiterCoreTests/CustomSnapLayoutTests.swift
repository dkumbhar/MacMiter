import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

@Suite struct CustomSnapLayoutTests {
    let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)

    @Test func defaultPresetsAreValidAndNonEmpty() {
        let presets = CustomSnapLayout.defaultPresets
        #expect(presets.count >= 5)
        for preset in presets {
            #expect(!preset.name.isEmpty)
            #expect(!preset.zones.isEmpty)
            for zone in preset.zones {
                #expect(zone.normalizedRect.minX >= 0)
                #expect(zone.normalizedRect.minY >= 0)
                #expect(zone.normalizedRect.maxX <= 1.001)
                #expect(zone.normalizedRect.maxY <= 1.001)
            }
        }
    }

    @Test func customZoneFrameCalculation() {
        let leftSidebarZone = CustomSnapZone(name: "Sidebar", normalizedRect: CGRect(x: 0, y: 0, width: 0.3, height: 1.0))
        let mainZone = CustomSnapZone(name: "Main", normalizedRect: CGRect(x: 0.3, y: 0, width: 0.7, height: 1.0))

        let sidebarFrame = SnapGeometry.frame(for: leftSidebarZone, in: visible, scale: 2)
        let mainFrame = SnapGeometry.frame(for: mainZone, in: visible, scale: 2)

        #expect(sidebarFrame.minX == 0)
        #expect(sidebarFrame.minY == 25)
        #expect(sidebarFrame.width == 432) // 30% of 1440
        #expect(sidebarFrame.height == 875)

        #expect(mainFrame.minX == 432)
        #expect(mainFrame.minY == 25)
        #expect(mainFrame.width == 1008) // 70% of 1440
        #expect(mainFrame.height == 875)
    }

    @Test func customSnapLayoutPersistence() throws {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        let store = FileCustomSnapLayoutStore(fileURL: tempURL)

        let customLayout = CustomSnapLayout(
            name: "Three Horizontal Bars",
            zones: [
                CustomSnapZone(name: "Top", normalizedRect: CGRect(x: 0, y: 0, width: 1.0, height: 0.33)),
                CustomSnapZone(name: "Middle", normalizedRect: CGRect(x: 0, y: 0.33, width: 1.0, height: 0.34)),
                CustomSnapZone(name: "Bottom", normalizedRect: CGRect(x: 0, y: 0.67, width: 1.0, height: 0.33)),
            ]
        )

        let snapshot = CustomSnapLayoutSnapshot(layouts: [customLayout], activeLayoutID: customLayout.id)
        try store.save(snapshot)

        let loaded = try store.load()
        #expect(loaded.layouts.count == 1)
        #expect(loaded.layouts[0].name == "Three Horizontal Bars")
        #expect(loaded.layouts[0].zones.count == 3)
        #expect(loaded.activeLayoutID == customLayout.id)
    }
}
