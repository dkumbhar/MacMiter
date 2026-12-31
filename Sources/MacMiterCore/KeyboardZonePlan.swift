import CoreGraphics
import Foundation

package struct KeyboardZoneChoice: Identifiable, Equatable, Sendable {
    package let zone: CustomSnapZone
    package let number: Int?
    package let frame: CGRect
    package var id: UUID { zone.id }
}

/// Immutable placement intent. Does not own a registry, input hook, or mutator.
package struct KeyboardZonePlan: Sendable {
    package let window: WindowDescriptor
    package let display: DisplayDescriptor
    package let layout: CustomSnapLayout
    package let choices: [KeyboardZoneChoice]
    private let margin: CGFloat
    private let gap: CGFloat

    package static func make(window: WindowDescriptor, display: DisplayDescriptor, layout: CustomSnapLayout,
                             settings: SnapSettings) -> Self? {
        guard !window.isMinimized, window.capabilities.isSuperset(of: [.move, .resize]),
              window.displayID == display.id, !display.visibleFrame.isEmpty,
              settings.outerMargin.isFinite, settings.innerGap.isFinite else { return nil }
        var choices: [KeyboardZoneChoice] = []
        var seen: Set<UUID> = []
        for zone in layout.zones.prefix(256) {
            let rect = zone.normalizedRect
            guard rect.origin.x.isFinite, rect.origin.y.isFinite,
                  rect.size.width.isFinite, rect.size.height.isFinite,
                  rect.origin.x >= 0, rect.origin.y >= 0, rect.size.width > 0, rect.size.height > 0,
                  rect.maxX <= 1.000_001, rect.maxY <= 1.000_001, seen.insert(zone.id).inserted else { continue }
            let target = SnapGeometry.frame(for: zone, in: display.visibleFrame, scale: display.scale,
                                            outerMargin: settings.outerMargin, innerGap: settings.innerGap)
            guard !target.isEmpty, display.visibleFrame.contains(target) else { continue }
            choices.append(.init(zone: zone, number: choices.count < 9 ? choices.count + 1 : nil, frame: target))
        }
        guard !choices.isEmpty else { return nil }
        return Self(window: window, display: display, layout: layout, choices: choices,
                    margin: settings.outerMargin, gap: settings.innerGap)
    }

    package func matches(window current: WindowDescriptor?, display currentDisplay: DisplayDescriptor?,
                         layout currentLayout: CustomSnapLayout?, settings: SnapSettings) -> Bool {
        guard let current else { return false }
        return current.id == window.id && current.frame == window.frame && current.displayID == display.id
            && !current.isMinimized && current.capabilities.isSuperset(of: [.move, .resize])
            && currentDisplay == display && currentLayout == layout
            && settings.outerMargin == margin && settings.innerGap == gap
    }
}
