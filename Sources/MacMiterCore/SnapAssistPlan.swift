import CoreGraphics

/// The exact halves supported by the explicit Snap Assist command; ordinary snap cycling does not use this type.
public enum SnapHalf: Equatable, Sendable {
    case left, right

    var position: SnapPosition { self == .left ? .leftHalf : .rightHalf }
    var opposite: SnapHalf { self == .left ? .right : .left }
}

package struct SnapAssistPlan: Sendable {
    package let anchorID: WindowID
    package let side: SnapHalf
    package let display: DisplayDescriptor
    package let firstFrame: CGRect
    package let secondFrame: CGRect

    package var firstAction: WindowAction { .snapExactHalf(side, display: display, expectedFrame: firstFrame) }

    package static func make(anchor: WindowDescriptor, side: SnapHalf, display: DisplayDescriptor, settings: SnapSettings) -> Self? {
        guard anchor.displayID == display.id, isEligible(anchor),
              settings.outerMargin.isFinite, settings.innerGap.isFinite else { return nil }
        let first = SnapGeometry.frame(for: side.position, in: display.visibleFrame, scale: display.scale, settings: settings)
        let second = SnapGeometry.frame(for: side.opposite.position, in: display.visibleFrame, scale: display.scale, settings: settings)
        guard !first.isEmpty, !second.isEmpty, display.visibleFrame.contains(first), display.visibleFrame.contains(second),
              first.intersection(second).isEmpty else { return nil }
        return Self(anchorID: anchor.id, side: side, display: display, firstFrame: first, secondFrame: second)
    }

    package func candidates(in windows: [WindowDescriptor]) -> [WindowDescriptor] {
        windows.filter { $0.id != anchorID && $0.displayID == display.id && Self.isEligible($0) }
    }

    package func anchorIsPlaced(in windows: [WindowDescriptor]) -> Bool {
        guard let anchor = windows.first(where: { $0.id == anchorID }), anchor.displayID == display.id,
              Self.isEligible(anchor) else { return false }
        return Self.matches(actual: anchor.frame, expected: firstFrame)
    }

    package func followUp(for id: WindowID, in windows: [WindowDescriptor], display current: DisplayDescriptor?,
                          settings: SnapSettings) -> WindowAction? {
        guard current == display, anchorIsPlaced(in: windows), let anchor = windows.first(where: { $0.id == anchorID }),
              let latest = Self.make(anchor: anchor, side: side, display: display, settings: settings),
              latest.firstFrame == firstFrame, latest.secondFrame == secondFrame,
              candidates(in: windows).contains(where: { $0.id == id }) else { return nil }
        return .snapExactHalf(side.opposite, display: display, expectedFrame: secondFrame)
    }

    package static func matches(actual: CGRect, expected: CGRect) -> Bool {
        // Small AX rounding differences are acceptable; app-constrained widths and moves are not.
        abs(actual.minX - expected.minX) <= 2 && abs(actual.minY - expected.minY) <= 2 &&
            abs(actual.width - expected.width) <= 2 && abs(actual.height - expected.height) <= 2
    }

    private static func isEligible(_ window: WindowDescriptor) -> Bool {
        !window.isMinimized && window.capabilities.isSuperset(of: [.move, .resize])
    }
}
