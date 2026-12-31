import CoreGraphics
import Foundation

public enum WindowAction: Equatable, Sendable {
    case focus
    case close
    case snap(SnapPosition)
    /// Explicit literal half. Rejects stale display/geometry and records the pre-snap frame for Restore.
    case snapExactHalf(SnapHalf, display: DisplayDescriptor, expectedFrame: CGRect)
    case setFrame(CGRect)
    case moveToNextDisplay
    case moveToPreviousDisplay
    /// Return to the frame the window had before the first snap.
    case restore
}

public protocol WindowActionServiceProtocol: Sendable {
    func perform(_ action: WindowAction, on id: WindowID) async -> WindowActionResult
}

/// Platform adapter that actually mutates windows (Accessibility in production).
public protocol WindowMutating: Sendable {
    func setFrame(_ frame: CGRect, of token: WindowToken) async -> WindowActionResult
    func focus(_ token: WindowToken) async -> WindowActionResult
    func close(_ token: WindowToken) async -> WindowActionResult
}

/// Sole dispatcher of window moves, resizes, focus and close. Validates permission, window liveness,
/// capabilities and display bounds, and returns a typed result.
public actor WindowActionService: WindowActionServiceProtocol {
    static let maxRememberedFrames = 64

    private let registry: WindowRegistry
    private let displays: DisplayRegistry
    private let permissions: PermissionService
    private let mutator: any WindowMutating
    private let settingsStore: (any SnapSettingsStore)?
    /// Frame before the first snap, per window. Insertion-ordered and bounded.
    private var savedFrames: [(id: WindowID, frame: CGRect)] = []

    public init(
        registry: WindowRegistry,
        displays: DisplayRegistry,
        permissions: PermissionService,
        mutator: any WindowMutating,
        settingsStore: (any SnapSettingsStore)? = nil
    ) {
        self.registry = registry
        self.displays = displays
        self.permissions = permissions
        self.mutator = mutator
        self.settingsStore = settingsStore
    }

    public func perform(_ action: WindowAction, on id: WindowID) async -> WindowActionResult {
        guard await permissions.status(for: .accessibility) == .granted else { return .permissionDenied }
        guard let (window, token) = await registry.resolve(id) else {
            forget(id)
            return .staleWindow
        }
        switch action {
        case .focus:
            guard window.capabilities.contains(.focus) else { return .unsupportedOperation }
            return await mutator.focus(token)
        case .close:
            guard window.capabilities.contains(.close) else { return .unsupportedOperation }
            let result = await mutator.close(token)
            if result == .success { forget(id) }
            return result
        case .snap(let position):
            return await snap(position, window: window, token: token)
        case .snapExactHalf(let side, let display, let expectedFrame):
            return await snapExactHalf(side, display: display, expectedFrame: expectedFrame, window: window, token: token)
        case .setFrame(let targetFrame):
            return await setFrame(targetFrame, window: window, token: token)
        case .moveToNextDisplay:
            return await moveDisplay(direction: 1, window: window, token: token)
        case .moveToPreviousDisplay:
            return await moveDisplay(direction: -1, window: window, token: token)
        case .restore:
            return await restore(window: window, token: token)
        }
    }

    private func moveDisplay(direction: Int, window: WindowDescriptor, token: WindowToken) async -> WindowActionResult {
        guard window.capabilities.isSuperset(of: [.move, .resize]), !window.isMinimized else {
            return .unsupportedOperation
        }
        let allDisplays = await displays.snapshot()
        guard allDisplays.count > 1 else { return .displayUnavailable }
        guard let currentDisplay = await displays.display(for: window.frame) else { return .displayUnavailable }
        guard let currentIndex = allDisplays.firstIndex(where: { $0.id == currentDisplay.id }) else { return .displayUnavailable }

        let targetIndex = (currentIndex + direction + allDisplays.count) % allDisplays.count
        let targetDisplay = allDisplays[targetIndex]

        let clamped = SnapGeometry.proportionalFrame(
            for: window.frame,
            from: currentDisplay.visibleFrame,
            to: targetDisplay.visibleFrame,
            scale: targetDisplay.scale
        )

        let result = await mutator.setFrame(clamped, of: token)
        if result == .success {
            remember(window.frame, for: window.id)
            await registry.refresh(pid: window.pid)
        }
        return result
    }

    private func cyclePosition(
        for position: SnapPosition, currentFrame: CGRect, display: DisplayDescriptor, settings: SnapSettings?
    ) -> SnapPosition {
        let stages: [SnapPosition]
        switch position {
        case .leftHalf: stages = [.leftHalf, .leftTwoThirds, .leftThird]
        case .rightHalf: stages = [.rightHalf, .rightTwoThirds, .rightThird]
        default: return position
        }

        // Compare against exactly the same geometry that will be applied, including margins and gaps.
        let matched = stages.firstIndex { stage in
            let candidate = SnapGeometry.frame(for: stage, in: display.visibleFrame, scale: display.scale, settings: settings)
            return abs(currentFrame.minX - candidate.minX) <= 2 && abs(currentFrame.minY - candidate.minY) <= 2 &&
                abs(currentFrame.width - candidate.width) <= 2 && abs(currentFrame.height - candidate.height) <= 2
        }
        guard let matched else { return position }
        return stages[(matched + 1) % stages.count]
    }

    private func snap(_ position: SnapPosition, window: WindowDescriptor, token: WindowToken) async -> WindowActionResult {
        guard window.capabilities.isSuperset(of: [.move, .resize]), !window.isMinimized else {
            return .unsupportedOperation
        }
        guard let display = await displays.display(for: window.frame) else { return .displayUnavailable }
        let settings = try? settingsStore?.load()
        let effectivePosition = cyclePosition(for: position, currentFrame: window.frame, display: display, settings: settings)
        let target = SnapGeometry.frame(for: effectivePosition, in: display.visibleFrame, scale: display.scale, settings: settings)
        return await applySnapFrame(target, to: window, token: token)
    }

    private func snapExactHalf(_ side: SnapHalf, display expectedDisplay: DisplayDescriptor, expectedFrame: CGRect,
                               window: WindowDescriptor, token: WindowToken) async -> WindowActionResult {
        guard window.capabilities.isSuperset(of: [.move, .resize]), !window.isMinimized else { return .unsupportedOperation }
        guard window.displayID == expectedDisplay.id, let display = await displays.display(for: window.frame),
              display == expectedDisplay else { return .displayUnavailable }
        let settings: SnapSettings
        do { settings = try settingsStore?.load() ?? .defaults }
        catch { return .conflict }
        guard let plan = SnapAssistPlan.make(anchor: window, side: side, display: display, settings: settings),
              plan.firstFrame == expectedFrame, !Task.isCancelled else { return .conflict }
        return await applySnapFrame(plan.firstFrame, to: window, token: token)
    }

    private func applySnapFrame(_ target: CGRect, to window: WindowDescriptor, token: WindowToken) async -> WindowActionResult {
        let result = await mutator.setFrame(target, of: token)
        if result == .success {
            remember(window.frame, for: window.id) // only if this window has no saved frame yet
            await registry.refresh(pid: window.pid)
        }
        return result
    }

    private func setFrame(_ targetFrame: CGRect, window: WindowDescriptor, token: WindowToken) async -> WindowActionResult {
        guard window.capabilities.isSuperset(of: [.move, .resize]), !window.isMinimized else {
            return .unsupportedOperation
        }
        guard let display = await displays.display(for: targetFrame) else { return .displayUnavailable }
        let clamped = SnapGeometry.clamped(targetFrame, to: display.visibleFrame)
        let result = await mutator.setFrame(clamped, of: token)
        if result == .success {
            await registry.refresh(pid: window.pid)
        }
        return result
    }

    private func restore(window: WindowDescriptor, token: WindowToken) async -> WindowActionResult {
        guard let saved = savedFrames.first(where: { $0.id == window.id })?.frame else {
            return .unsupportedOperation
        }
        guard window.capabilities.isSuperset(of: [.move, .resize]) else { return .unsupportedOperation }
        // The original display may be gone (AC-07): fall back to the nearest remaining one and clamp.
        guard let display = await displays.display(for: saved) else { return .displayUnavailable }
        let target = SnapGeometry.clamped(saved, to: display.visibleFrame)
        let result = await mutator.setFrame(target, of: token)
        if result == .success {
            forget(window.id)
            await registry.refresh(pid: window.pid)
        }
        return result
    }

    private func remember(_ frame: CGRect, for id: WindowID) {
        guard !savedFrames.contains(where: { $0.id == id }) else { return }
        savedFrames.append((id, frame))
        if savedFrames.count > Self.maxRememberedFrames { savedFrames.removeFirst() }
    }

    private func forget(_ id: WindowID) { savedFrames.removeAll { $0.id == id } }
}
