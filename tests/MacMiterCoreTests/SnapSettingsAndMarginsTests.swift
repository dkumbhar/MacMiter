import CoreGraphics
import Foundation
import Testing
@testable import MacMiterCore

@Suite struct SnapSettingsAndMarginsTests {
    let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)

    @Test func trueCenterAt80PercentScreenDimensions() {
        let frame = SnapGeometry.centerFrame(in: visible, scale: 2, proportion: 0.80)
        // 80% of 1440 = 1152, 80% of 875 = 700
        #expect(frame.width == 1152.0)
        #expect(frame.height == 700.0)
        // Origin centered
        #expect(frame.minX == 144.0)
        #expect(frame.minY == 112.5)
        #expect(visible.contains(frame))
    }

    @Test func almostMaximizeWithCustomMargin() {
        let frame = SnapGeometry.almostMaximizeFrame(in: visible, scale: 2, margin: 30)
        #expect(frame.minX == 30.0)
        #expect(frame.minY == 55.0)
        #expect(frame.width == 1380.0)
        #expect(frame.height == 815.0)
        #expect(visible.contains(frame))
    }

    @Test func snapHalvesWithOuterMarginsAndInnerGaps() {
        let settings = SnapSettings(outerMargin: 10, innerGap: 10)
        let left = SnapGeometry.frame(for: .leftHalf, in: visible, scale: 2, settings: settings)
        let right = SnapGeometry.frame(for: .rightHalf, in: visible, scale: 2, settings: settings)

        // Effective area: x=10, y=35, w=1420, h=855
        // Left width: 1420 / 2 - 5 = 705
        #expect(left.minX == 10.0)
        #expect(left.minY == 35.0)
        #expect(left.width == 705.0)
        #expect(left.height == 855.0)

        // Right origin: 10 + 710 + 5 = 725
        #expect(right.minX == 725.0)
        #expect(right.minY == 35.0)
        #expect(right.width == 705.0)
        #expect(right.height == 855.0)

        // Gap between left and right is 10
        #expect(right.minX - left.maxX == 10.0)
    }

    @Test func nativeTilingIsDefaultAndSavedCustomDragOptInIsPreserved() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = FileSnapSettingsStore(fileURL: file)
        #expect(try !store.load().edgeSnappingEnabled)
        try store.save(SnapSettings(edgeSnappingEnabled: true))
        #expect(try store.load().edgeSnappingEnabled)
    }

    @Test func snapSettingsPersistenceRoundTrip() throws {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        let store = FileSnapSettingsStore(fileURL: tempURL)

        var settings = SnapSettings()
        settings.outerMargin = 12
        settings.innerGap = 8
        settings.almostMaximizeMargin = 25
        settings.centerProportion = 0.85
        settings.edgeSnappingEnabled = false

        try store.save(settings)
        let loaded = try store.load()

        #expect(loaded.outerMargin == 12.0)
        #expect(loaded.innerGap == 8.0)
        #expect(loaded.almostMaximizeMargin == 25.0)
        #expect(loaded.centerProportion == 0.85)
        #expect(!loaded.edgeSnappingEnabled)
    }
}
