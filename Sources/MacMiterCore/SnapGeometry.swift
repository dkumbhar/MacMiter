import CoreGraphics

public enum SnapPosition: String, CaseIterable, Codable, Sendable {
    case leftHalf, rightHalf
    case topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird
    case leftTwoThirds, rightTwoThirds
    case maximize
    /// Centered in the visible frame (default 75% x 80% or configurable 80% true center).
    case center
    /// Almost maximize with configurable margin/gaps or 90% of visible frame.
    case almostMaximize
}

public enum SnapGeometry {
    /// Target frame for a snap inside `visible` (menu bar and Dock already excluded). Split points are
    /// aligned to device pixels (`scale`), and the second half takes the remainder, so adjacent snaps tile
    /// with no gap or overlap even for odd sizes and negative origins.
    public static func frame(
        for position: SnapPosition,
        in visible: CGRect,
        scale: CGFloat,
        settings: SnapSettings? = nil
    ) -> CGRect {
        let s = max(scale, 1)
        let outerMargin = settings?.outerMargin ?? 0
        let innerGap = settings?.innerGap ?? 0

        // If outer margins are applied, compute the effective inner bounding area
        let effectiveVisible: CGRect
        if outerMargin > 0 && outerMargin * 2 < visible.width && outerMargin * 2 < visible.height {
            effectiveVisible = CGRect(
                x: visible.minX + outerMargin,
                y: visible.minY + outerMargin,
                width: visible.width - 2 * outerMargin,
                height: visible.height - 2 * outerMargin
            )
        } else {
            effectiveVisible = visible
        }

        let x = effectiveVisible.minX, y = effectiveVisible.minY, w = effectiveVisible.width, h = effectiveVisible.height

        let halfGap = innerGap > 0 ? (innerGap * s / 2).rounded(.down) / s : 0
        let leftWidth = (w * s / 2).rounded(.down) / s
        let topHeight = (h * s / 2).rounded(.down) / s
        let thirdWidth = (w * s / 3).rounded(.down) / s
        let twoThirdsWidth = (w * s * 2 / 3).rounded(.down) / s

        let midX = x + leftWidth
        let midY = y + topHeight

        func centered(_ widthFraction: (Int, Int), _ heightFraction: (Int, Int)) -> CGRect {
            let width = (w * s * CGFloat(widthFraction.0) / CGFloat(widthFraction.1)).rounded(.down) / s
            let height = (h * s * CGFloat(heightFraction.0) / CGFloat(heightFraction.1)).rounded(.down) / s
            let originX = x + ((w - width) * s / 2).rounded(.down) / s
            let originY = y + ((h - height) * s / 2).rounded(.down) / s
            return CGRect(x: originX, y: originY, width: width, height: height)
        }

        switch position {
        case .maximize:
            return effectiveVisible
        case .center:
            if let settings, settings.centerProportion != 0.75 {
                return centerFrame(in: effectiveVisible, scale: s, proportion: settings.centerProportion)
            }
            return centered((3, 4), (4, 5))
        case .almostMaximize:
            if let settings, settings.almostMaximizeMargin != 20 {
                return almostMaximizeFrame(in: visible, scale: s, margin: settings.almostMaximizeMargin)
            }
            return centered((9, 10), (9, 10))
        case .leftHalf:
            let width = max(10, leftWidth - halfGap)
            return CGRect(x: x, y: y, width: width, height: h)
        case .rightHalf:
            let originX = midX + halfGap
            let width = max(10, w - leftWidth - halfGap)
            return CGRect(x: originX, y: y, width: width, height: h)
        case .topHalf:
            let height = max(10, topHeight - halfGap)
            return CGRect(x: x, y: y, width: w, height: height)
        case .bottomHalf:
            let originY = midY + halfGap
            let height = max(10, h - topHeight - halfGap)
            return CGRect(x: x, y: originY, width: w, height: height)
        case .topLeft:
            return CGRect(x: x, y: y, width: max(10, leftWidth - halfGap), height: max(10, topHeight - halfGap))
        case .topRight:
            return CGRect(x: midX + halfGap, y: y, width: max(10, w - leftWidth - halfGap), height: max(10, topHeight - halfGap))
        case .bottomLeft:
            return CGRect(x: x, y: midY + halfGap, width: max(10, leftWidth - halfGap), height: max(10, h - topHeight - halfGap))
        case .bottomRight:
            return CGRect(x: midX + halfGap, y: midY + halfGap, width: max(10, w - leftWidth - halfGap), height: max(10, h - topHeight - halfGap))
        case .leftThird:
            return CGRect(x: x, y: y, width: max(10, thirdWidth - halfGap), height: h)
        case .centerThird:
            return CGRect(x: x + thirdWidth + halfGap, y: y, width: max(10, thirdWidth - 2 * halfGap), height: h)
        case .rightThird:
            return CGRect(x: x + twoThirdsWidth + halfGap, y: y, width: max(10, w - twoThirdsWidth - halfGap), height: h)
        case .leftTwoThirds:
            return CGRect(x: x, y: y, width: max(10, twoThirdsWidth - halfGap), height: h)
        case .rightTwoThirds:
            return CGRect(x: x + thirdWidth + halfGap, y: y, width: max(10, w - thirdWidth - halfGap), height: h)
        }
    }

    /// True center frame at configurable proportion (default 0.8 = 80% screen dimensions), aligned to device pixels.
    public static func centerFrame(in visible: CGRect, scale: CGFloat, proportion: CGFloat = 0.80) -> CGRect {
        let s = max(scale, 1)
        let p = min(max(0.2, proportion), 1.0)
        let width = (visible.width * p * s).rounded(.down) / s
        let height = (visible.height * p * s).rounded(.down) / s
        let originX = visible.minX + ((visible.width - width) * s / 2).rounded(.down) / s
        let originY = visible.minY + ((visible.height - height) * s / 2).rounded(.down) / s
        return CGRect(x: originX, y: originY, width: width, height: height)
    }

    /// Almost-maximize frame with configurable outer margin/gaps, aligned to device pixels.
    public static func almostMaximizeFrame(in visible: CGRect, scale: CGFloat, margin: CGFloat = 20) -> CGRect {
        let s = max(scale, 1)
        let m = max(0, margin)
        let effectiveMargin = min(m, min(visible.width / 4, visible.height / 4))
        let width = visible.width - 2 * effectiveMargin
        let height = visible.height - 2 * effectiveMargin
        let originX = visible.minX + effectiveMargin
        let originY = visible.minY + effectiveMargin
        return CGRect(
            x: (originX * s).rounded(.down) / s,
            y: (originY * s).rounded(.down) / s,
            width: (width * s).rounded(.down) / s,
            height: (height * s).rounded(.down) / s
        )
    }

    /// Calculates a target frame for a custom snap zone relative to the visible area, honoring device scale and margins.
    public static func frame(
        for zone: CustomSnapZone,
        in visible: CGRect,
        scale: CGFloat,
        outerMargin: CGFloat = 0,
        innerGap: CGFloat = 0
    ) -> CGRect {
        let s = max(scale, 1)
        let area: CGRect
        if outerMargin > 0 && outerMargin * 2 < visible.width && outerMargin * 2 < visible.height {
            area = CGRect(
                x: visible.minX + outerMargin,
                y: visible.minY + outerMargin,
                width: visible.width - 2 * outerMargin,
                height: visible.height - 2 * outerMargin
            )
        } else {
            area = visible
        }

        let rawX = area.minX + (zone.normalizedRect.minX * area.width)
        let rawY = area.minY + (zone.normalizedRect.minY * area.height)
        let rawW = zone.normalizedRect.width * area.width
        let rawH = zone.normalizedRect.height * area.height

        let halfGap = innerGap > 0 ? (innerGap * s / 2).rounded(.down) / s : 0
        let insetX = (zone.normalizedRect.minX > 0.001) ? halfGap : 0
        let insetY = (zone.normalizedRect.minY > 0.001) ? halfGap : 0
        let reduceW = ((zone.normalizedRect.minX > 0.001 ? halfGap : 0) + (zone.normalizedRect.maxX < 0.999 ? halfGap : 0))
        let reduceH = ((zone.normalizedRect.minY > 0.001 ? halfGap : 0) + (zone.normalizedRect.maxY < 0.999 ? halfGap : 0))

        let alignedX = ((rawX + insetX) * s).rounded(.down) / s
        let alignedY = ((rawY + insetY) * s).rounded(.down) / s
        let alignedW = max(50, ((rawW - reduceW) * s).rounded() / s)
        let alignedH = max(50, ((rawH - reduceH) * s).rounded() / s)

        return clamped(CGRect(x: alignedX, y: alignedY, width: alignedW, height: alignedH), to: visible)
    }

    /// Calculates relative proportional size and position for multi-display throw.
    public static func proportionalFrame(
        for sourceFrame: CGRect,
        from currentVis: CGRect,
        to targetVis: CGRect,
        scale: CGFloat
    ) -> CGRect {
        let s = max(scale, 1)
        let relX = (sourceFrame.minX - currentVis.minX) / max(currentVis.width, 1)
        let relY = (sourceFrame.minY - currentVis.minY) / max(currentVis.height, 1)
        let relW = sourceFrame.width / max(currentVis.width, 1)
        let relH = sourceFrame.height / max(currentVis.height, 1)

        let newW = min((relW * targetVis.width * s).rounded() / s, targetVis.width)
        let newH = min((relH * targetVis.height * s).rounded() / s, targetVis.height)
        let newX = targetVis.minX + ((relX * targetVis.width) * s).rounded() / s
        let newY = targetVis.minY + ((relY * targetVis.height) * s).rounded() / s

        let unclamped = CGRect(x: newX, y: newY, width: newW, height: newH)
        return clamped(unclamped, to: targetVis)
    }

    /// Moves/shrinks `frame` so it lies fully inside `area`.
    public static func clamped(_ frame: CGRect, to area: CGRect) -> CGRect {
        let width = min(frame.width, area.width)
        let height = min(frame.height, area.height)
        let x = min(max(frame.minX, area.minX), area.maxX - width)
        let y = min(max(frame.minY, area.minY), area.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
