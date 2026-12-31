import CoreGraphics

/// Matches `CGDirectDisplayID`.
public typealias DisplayID = UInt32

/// All rectangles use **top-left-origin global coordinates** (the same space as Accessibility and Quartz
/// window frames): the primary display's top-left corner is (0,0), y grows downward, and displays left of or
/// above the primary have negative coordinates.
public struct DisplayDescriptor: Equatable, Sendable, Identifiable {
    public let id: DisplayID
    public let frame: CGRect
    /// Frame minus menu bar and Dock.
    public let visibleFrame: CGRect
    public let scale: CGFloat
    public let isPrimary: Bool

    public init(id: DisplayID, frame: CGRect, visibleFrame: CGRect, scale: CGFloat, isPrimary: Bool) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.scale = scale
        self.isPrimary = isPrimary
    }
}

public enum DisplayEvent: Equatable, Sendable {
    case added(DisplayDescriptor)
    case removed(DisplayID)
    case changed(DisplayDescriptor)
    case primaryChanged(DisplayID)
}

public protocol DisplayRegistryProtocol: Sendable {
    func snapshot() async -> [DisplayDescriptor]
    func events() -> AsyncStream<DisplayEvent>
}

public enum ScreenCoordinates {
    /// Converts an AppKit rectangle (bottom-left origin) to top-left-origin global coordinates.
    /// `primaryHeight` is the height of the primary display, whose AppKit frame origin is (0,0).
    public static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

public enum DisplayTopology {
    /// Events needed to move from `old` to `new`. Empty when nothing meaningful changed.
    public static func diff(old: [DisplayDescriptor], new: [DisplayDescriptor]) -> [DisplayEvent] {
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newByID = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var events: [DisplayEvent] = []
        for d in old where newByID[d.id] == nil { events.append(.removed(d.id)) }
        for d in new where oldByID[d.id] == nil { events.append(.added(d)) }
        for d in new {
            if let previous = oldByID[d.id], previous != d { events.append(.changed(d)) }
        }
        let oldPrimary = old.first(where: \.isPrimary)?.id
        if let newPrimary = new.first(where: \.isPrimary)?.id, newPrimary != oldPrimary {
            events.append(.primaryChanged(newPrimary))
        }
        return events
    }

    /// The display with the largest overlap with `frame`; if none overlaps, the nearest one. Nil only when
    /// there are no displays.
    public static func bestDisplay(for frame: CGRect, in displays: [DisplayDescriptor]) -> DisplayDescriptor? {
        var best: (display: DisplayDescriptor, area: CGFloat)?
        for d in displays {
            let i = d.frame.intersection(frame)
            let area = i.isNull ? 0 : i.width * i.height
            if best == nil || area > best!.area { best = (d, area) }
        }
        guard let best else { return nil }
        if best.area > 0 { return best.display }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return displays.min { distance(from: center, to: $0.frame) < distance(from: center, to: $1.frame) }
    }

    private static func distance(from p: CGPoint, to r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}
