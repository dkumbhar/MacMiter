import AppKit
import CoreGraphics
import Foundation

/// Type of drag event detected by the pointer observer.
public enum DragEvent: Equatable, Sendable {
    case dragged(CGPoint)
    case ended(CGPoint)
}

/// Abstract pointer/drag event observer for edge snapping.
public protocol DragObserving: Sendable {
    func start(_ handler: @escaping @Sendable (DragEvent) -> Void)
    func stop()
}

/// Shipped drag observer using public AppKit NSEvent global monitor.
public final class SystemDragObserver: DragObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var draggedMonitor: Any?
    private var mouseUpMonitor: Any?
    private var generation = 0

    public init() {}

    public func start(_ handler: @escaping @Sendable (DragEvent) -> Void) {
        let wanted = lock.withLock { () -> Int in generation += 1; return generation }
        DispatchQueue.main.async { [self] in
            guard lock.withLock({ generation }) == wanted else { return }
            let dMon = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { _ in
                guard let primary = NSScreen.screens.first else { return }
                let loc = NSEvent.mouseLocation
                handler(.dragged(CGPoint(x: loc.x, y: primary.frame.height - loc.y)))
            }
            let uMon = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { _ in
                guard let primary = NSScreen.screens.first else { return }
                let loc = NSEvent.mouseLocation
                handler(.ended(CGPoint(x: loc.x, y: primary.frame.height - loc.y)))
            }
            lock.withLock {
                draggedMonitor = dMon
                mouseUpMonitor = uMon
            }
        }
    }

    public func stop() {
        lock.withLock { generation += 1 }
        DispatchQueue.main.async { [self] in
            let (d, u) = lock.withLock { () -> (Any?, Any?) in
                let res = (draggedMonitor, mouseUpMonitor)
                draggedMonitor = nil
                mouseUpMonitor = nil
                return res
            }
            if let d { NSEvent.removeMonitor(d) }
            if let u { NSEvent.removeMonitor(u) }
        }
    }
}

/// Identified snap preview target when dragging.
public enum SnapTarget: Equatable, Sendable {
    case preset(SnapPosition, targetFrame: CGRect)
    case customZone(CustomSnapZone, targetFrame: CGRect)

    public var targetFrame: CGRect {
        switch self {
        case .preset(_, let frame): frame
        case .customZone(_, let frame): frame
        }
    }
}

/// Pure calculation of snap targets from pointer location, display geometry, settings, and custom layouts.
public enum EdgeDragDetector {
    /// Detects whether pointer is in an edge snapping zone or a custom layout zone.
    public static func target(
        for point: CGPoint,
        in displays: [DisplayDescriptor],
        settings: SnapSettings,
        customLayout: CustomSnapLayout? = nil
    ) -> (display: DisplayDescriptor, target: SnapTarget)? {
        guard settings.edgeSnappingEnabled else { return nil }
        guard let display = displays.first(where: { $0.frame.contains(point) }) else { return nil }

        let vis = display.visibleFrame
        let threshold = settings.edgeThreshold
        let cornerThreshold = threshold * 2.5

        // Check if custom snap layout is active
        if let customLayout, !customLayout.zones.isEmpty {
            // Check if pointer falls inside one of the custom zones
            let relX = (point.x - vis.minX) / max(vis.width, 1)
            let relY = (point.y - vis.minY) / max(vis.height, 1)

            // If user is dragging in the screen area with a custom layout
            for zone in customLayout.zones {
                let rect = zone.normalizedRect
                if relX >= rect.minX && relX <= rect.maxX && relY >= rect.minY && relY <= rect.maxY {
                    let frame = SnapGeometry.frame(
                        for: zone,
                        in: vis,
                        scale: display.scale,
                        outerMargin: settings.outerMargin,
                        innerGap: settings.innerGap
                    )
                    return (display, .customZone(zone, targetFrame: frame))
                }
            }
        }

        // Standard Edge Snapping Detection
        let nearLeft = point.x <= display.frame.minX + threshold
        let nearRight = point.x >= display.frame.maxX - threshold
        let nearTop = point.y <= display.frame.minY + threshold
        let nearBottom = point.y >= display.frame.maxY - threshold

        let nearTopCorner = point.y <= display.frame.minY + cornerThreshold
        let nearBottomCorner = point.y >= display.frame.maxY - cornerThreshold
        let nearLeftCorner = point.x <= display.frame.minX + cornerThreshold
        let nearRightCorner = point.x >= display.frame.maxX - cornerThreshold

        // Corner priority
        if nearTop && nearLeftCorner || nearLeft && nearTopCorner {
            let frame = SnapGeometry.frame(for: .topLeft, in: vis, scale: display.scale, settings: settings)
            return (display, .preset(.topLeft, targetFrame: frame))
        }
        if nearTop && nearRightCorner || nearRight && nearTopCorner {
            let frame = SnapGeometry.frame(for: .topRight, in: vis, scale: display.scale, settings: settings)
            return (display, .preset(.topRight, targetFrame: frame))
        }
        if nearBottom && nearLeftCorner || nearLeft && nearBottomCorner {
            let frame = SnapGeometry.frame(for: .bottomLeft, in: vis, scale: display.scale, settings: settings)
            return (display, .preset(.bottomLeft, targetFrame: frame))
        }
        if nearBottom && nearRightCorner || nearRight && nearBottomCorner {
            let frame = SnapGeometry.frame(for: .bottomRight, in: vis, scale: display.scale, settings: settings)
            return (display, .preset(.bottomRight, targetFrame: frame))
        }

        // Edges
        if nearTop {
            let frame = SnapGeometry.frame(for: .maximize, in: vis, scale: display.scale, settings: settings)
            return (display, .preset(.maximize, targetFrame: frame))
        }
        if nearLeft {
            let frame = SnapGeometry.frame(for: .leftHalf, in: vis, scale: display.scale, settings: settings)
            return (display, .preset(.leftHalf, targetFrame: frame))
        }
        if nearRight {
            let frame = SnapGeometry.frame(for: .rightHalf, in: display.visibleFrame, scale: display.scale, settings: settings)
            return (display, .preset(.rightHalf, targetFrame: frame))
        }
        if nearBottom {
            let frame = SnapGeometry.frame(for: .bottomHalf, in: vis, scale: display.scale, settings: settings)
            return (display, .preset(.bottomHalf, targetFrame: frame))
        }

        return nil
    }
}

/// Abstract presenter for showing the visual snap outline preview.
public protocol SnapPreviewPresenting: Sendable {
    func showPreview(frame: CGRect, on display: DisplayDescriptor) async
    func hidePreview() async
}

/// Service that coordinates edge drag snapping and custom snapping zones.
public actor EdgeDragSnappingService: AppModule {
    public nonisolated let id: FeatureID = .snapping

    private let displays: DisplayRegistry
    private let registry: WindowRegistry
    private let actions: any WindowActionServiceProtocol
    private let observer: any DragObserving
    private let presenter: any SnapPreviewPresenting
    private let settingsStore: any SnapSettingsStore
    private let layoutStore: any CustomSnapLayoutStore

    private var running = false
    /// Settings and layouts are read once per drag (first event after the previous drag ended), not per event.
    private var sessionSettings: SnapSettings = .defaults
    private var sessionLayout: CustomSnapLayout?
    private var sessionLoaded = false
    /// The window the user grabbed: resolved from the first drag point of each drag, never from MRU order.
    private var draggedWindow: WindowID?
    private var currentTarget: (display: DisplayDescriptor, target: SnapTarget)?
    private var tasks: [Task<Void, Never>] = []

    public init(
        displays: DisplayRegistry,
        registry: WindowRegistry,
        actions: any WindowActionServiceProtocol,
        observer: any DragObserving,
        presenter: any SnapPreviewPresenting,
        settingsStore: any SnapSettingsStore,
        layoutStore: any CustomSnapLayoutStore
    ) {
        self.displays = displays
        self.registry = registry
        self.actions = actions
        self.observer = observer
        self.presenter = presenter
        self.settingsStore = settingsStore
        self.layoutStore = layoutStore
    }

    public func start() async throws {
        guard !running else { return }
        running = true
        currentTarget = nil
        sessionLoaded = false
        draggedWindow = nil

        let (events, continuation) = AsyncStream.makeStream(of: DragEvent.self, bufferingPolicy: .bufferingNewest(1))
        tasks = [
            Task { [weak self] in
                for await event in events {
                    guard !Task.isCancelled, let self else { return }
                    await self.handle(event)
                }
            }
        ]

        observer.start { event in
            continuation.yield(event)
        }
    }

    public func stop() async {
        guard running else { return }
        running = false
        observer.stop()
        for task in tasks { task.cancel() }
        tasks = []
        currentTarget = nil
        await presenter.hidePreview()
    }

    private func loadSessionConfiguration() {
        let settings = (try? settingsStore.load()) ?? .defaults
        let customLayouts = (try? layoutStore.load()) ?? .defaults
        sessionSettings = settings
        sessionLayout = settings.activeCustomLayoutID.flatMap { id in
            customLayouts.layouts.first(where: { $0.id == id })
        }
    }

    public func handle(_ event: DragEvent) async {
        guard running else { return }
        if !sessionLoaded {
            loadSessionConfiguration()
            sessionLoaded = true
            if case .dragged(let start) = event { draggedWindow = await window(at: start) }
        }
        // The next drag re-reads configuration, so settings changed between drags still take effect.
        if case .ended = event { sessionLoaded = false }
        let grabbed = draggedWindow
        if case .ended = event { draggedWindow = nil }
        let settings = sessionSettings
        guard settings.edgeSnappingEnabled else {
            if currentTarget != nil {
                currentTarget = nil
                await presenter.hidePreview()
            }
            return
        }

        let displayList = await displays.snapshot()
        let activeCustomLayout = sessionLayout

        switch event {
        case .dragged(let point):
            let detected = EdgeDragDetector.target(
                for: point,
                in: displayList,
                settings: settings,
                customLayout: activeCustomLayout
            )
            if let detected {
                currentTarget = detected
                await presenter.showPreview(frame: detected.target.targetFrame, on: detected.display)
            } else if currentTarget != nil {
                currentTarget = nil
                await presenter.hidePreview()
            }
        case .ended:
            if let target = currentTarget {
                currentTarget = nil
                await presenter.hidePreview()
                if let grabbed { await applySnap(target.target, to: grabbed) }
            }
        }
    }

    /// The visible window under `point`. Registry order is most-recently-used first, which matches front-to-back
    /// stacking closely enough to pick the window on top when several overlap. Nil when the drag starts on the
    /// desktop, a minimized window, or a window MacMiter cannot move, so nothing is snapped.
    private func window(at point: CGPoint) async -> WindowID? {
        await registry.snapshot().first { window in
            !window.isMinimized && window.capabilities.isSuperset(of: [.move, .resize]) && window.frame.contains(point)
        }?.id
    }

    private func applySnap(_ target: SnapTarget, to id: WindowID) async {
        switch target {
        case .preset(let position, _):
            _ = await actions.perform(.snap(position), on: id)
        case .customZone(_, let targetFrame):
            _ = await actions.perform(.setFrame(targetFrame), on: id)
        }
    }
}
