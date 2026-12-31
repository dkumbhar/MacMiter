import CoreGraphics

package struct PlannedWindowFrame: Equatable, Sendable {
    package let id: WindowID
    package let original: CGRect
    package let target: CGRect
    package let display: DisplayDescriptor

    package init(id: WindowID, original: CGRect, target: CGRect, display: DisplayDescriptor) {
        self.id = id
        self.original = original
        self.target = target
        self.display = display
    }
}

package enum PlacementOutcome: Equatable, Sendable {
    case placed, stale, unverified, interrupted
}

package struct PlacementReport: Sendable {
    package let outcomes: [PlacementOutcome]
    package let undo: [PlannedWindowFrame]

    package var message: String {
        let placed = outcomes.count { $0 == .placed }
        let stale = outcomes.count { $0 == .stale }
        let unverified = outcomes.count { $0 == .unverified }
        let interrupted = outcomes.count { $0 == .interrupted }
        var parts = ["\(placed) verified"]
        if stale > 0 { parts.append("\(stale) skipped (window or placement changed)") }
        if unverified > 0 { parts.append("\(unverified) unverified (window may have moved)") }
        if interrupted > 0 { parts.append("\(interrupted) not attempted") }
        return parts.joined(separator: "; ") + "."
    }
}

/// Shared by explicit batch workflows. It never calls AX itself or changes the existing action contract.
package actor VerifiedWindowPlacement {
    private let registry: WindowRegistry
    private let displays: DisplayRegistry
    private let permissions: PermissionService
    private let actions: any WindowActionServiceProtocol
    private var applying = false

    package init(registry: WindowRegistry, displays: DisplayRegistry, permissions: PermissionService,
                 actions: any WindowActionServiceProtocol) {
        self.registry = registry; self.displays = displays; self.permissions = permissions; self.actions = actions
    }

    package static func sameTopology(_ lhs: [DisplayDescriptor], _ rhs: [DisplayDescriptor]) -> Bool {
        lhs.sorted { $0.id < $1.id } == rhs.sorted { $0.id < $1.id }
    }

    /// Receipts can undo only changes we observed and still recognize. Lack of readback is never success.
    package func apply(_ placements: [PlannedWindowFrame], topology: [DisplayDescriptor],
                       whileValid: @Sendable () async -> Bool = { true }) async -> PlacementReport {
        guard !applying else { return PlacementReport(outcomes: Array(repeating: .interrupted, count: placements.count), undo: []) }
        applying = true
        defer { applying = false }
        var outcomes: [PlacementOutcome] = []
        var undo: [PlannedWindowFrame] = []
        var seen: Set<WindowID> = []
        for item in placements {
            guard !Task.isCancelled, await whileValid(), await permissions.status(for: .accessibility) == .granted,
                  Self.sameTopology(topology, await displays.snapshot()) else { break }
            guard seen.insert(item.id).inserted,
                  topology.contains(item.display), !item.target.isEmpty,
                  item.display.visibleFrame.contains(item.target),
                  DisplayTopology.bestDisplay(for: item.target, in: topology)?.id == item.display.id,
                  let pid = await registry.resolve(item.id)?.descriptor.pid else { outcomes.append(.stale); continue }
            await registry.refresh(pid: pid)
            guard let current = await registry.resolve(item.id)?.descriptor, !current.isMinimized,
                  current.capabilities.isSuperset(of: [.move, .resize]),
                  SnapAssistPlan.matches(actual: current.frame, expected: item.original) else { outcomes.append(.stale); continue }
            guard !Task.isCancelled, await whileValid(), Self.sameTopology(topology, await displays.snapshot()) else { break }
            let status = await actions.perform(.setFrame(item.target), on: item.id)
            if status == .permissionDenied { break }
            if status != .success { await registry.refresh(pid: pid) }
            let observed = await registry.resolve(item.id)?.descriptor
            if let observed, !SnapAssistPlan.matches(actual: observed.frame, expected: current.frame),
               let origin = DisplayTopology.bestDisplay(for: current.frame, in: topology), origin.visibleFrame.contains(current.frame) {
                undo.append(PlannedWindowFrame(id: item.id, original: observed.frame, target: current.frame, display: origin))
            }
            if status == .success, let observed, observed.displayID == item.display.id,
               SnapAssistPlan.matches(actual: observed.frame, expected: item.target) {
                outcomes.append(.placed)
            } else {
                outcomes.append(.unverified)
            }
        }
        outcomes += Array(repeating: .interrupted, count: placements.count - outcomes.count)
        return PlacementReport(outcomes: outcomes, undo: Array(undo.reversed()))
    }
}

package enum TilingPlan {
    package static func eligible(_ window: WindowDescriptor, display: DisplayDescriptor) -> Bool {
        window.displayID == display.id && !window.isMinimized && window.capabilities.isSuperset(of: [.move, .resize])
    }

    package static func make(windows: [WindowDescriptor], display: DisplayDescriptor, settings: SnapSettings) -> [PlannedWindowFrame]? {
        guard Set(windows.map(\.id)).count == windows.count, windows.allSatisfy({ eligible($0, display: display) }),
              settings.outerMargin.isFinite, settings.innerGap.isFinite else { return nil }
        let normalized: [CGRect]
        let left = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        let right = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let quarters = CustomSnapLayout.fourQuarters.zones.map(\.normalizedRect)
        switch windows.count {
        case 2: normalized = [left, right]
        case 3: normalized = [left, quarters[1], quarters[3]]
        case 4: normalized = quarters
        default: return nil
        }
        let placements = zip(windows, normalized).map { window, rect in
            let frame = SnapGeometry.frame(for: CustomSnapZone(name: "", normalizedRect: rect), in: display.visibleFrame,
                                            scale: display.scale, outerMargin: settings.outerMargin, innerGap: settings.innerGap)
            return PlannedWindowFrame(id: window.id, original: window.frame, target: frame, display: display)
        }
        for (index, item) in placements.enumerated() {
            guard !item.target.isEmpty, display.visibleFrame.contains(item.target),
                  placements[..<index].allSatisfy({ $0.target.intersection(item.target).isEmpty }) else { return nil }
        }
        return placements
    }
}
