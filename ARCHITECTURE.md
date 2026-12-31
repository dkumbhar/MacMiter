# Architecture and contracts

## Stack
Native Swift / SwiftUI / AppKit. Public Accessibility APIs for eligible window actions, ScreenCaptureKit for authorized previews, NSWorkspace and NSScreen for application/display lifecycle. Prefer Swift Package Manager. Exact deployment SDK verified in T00.

## Core protocols (illustrative contracts, adapt signatures only with approval)
```swift
protocol WindowRegistryProtocol {
    func snapshot() async -> [WindowDescriptor]
    func events() -> AsyncStream<WindowEvent>
}
protocol WindowActionServiceProtocol {
    func perform(_ action: WindowAction, on id: WindowID) async -> WindowActionResult
}
protocol DisplayRegistryProtocol {
    func snapshot() async -> [DisplayDescriptor]
    func events() -> AsyncStream<DisplayEvent>
}
protocol CapabilityRegistryProtocol {
    func status(for feature: FeatureID) async -> CapabilityStatus
}
```
`WindowID` must be session-scoped and resilient to AX element invalidation; never use titles as identity. `WindowDescriptor` includes app bundle ID, PID, display association, title if available, frame, minimized state, and capability flags. Event delivery must be cancellable and deduplicated.

## Ownership
- WindowRegistry: source of truth for eligible windows, no window mutations.
- WindowActionService: sole dispatcher of AX move/resize/focus/close, validates bounds and permissions, returns typed errors.
- DisplayRegistry: display IDs, bounds, scale and topology change notifications; no hardcoded monitor index.
- ShortcutService/InputEventService: exclusive ownership of hotkeys and taps, conflict arbitration, safe shutdown.
- PermissionService: OS authorization and change detection; never fakes permission.
- CapabilityRegistry: status = available / permissionRequired / unsupportedOS / unsupportedApp / disabled / failed, with user-facing reason.
- CaptureService: permission-gated on-demand thumbnails with TTL and memory cap; no persistent screenshot logging.
- DockLockService: isolated optional experiment, watchdog/kill switch and rollback; cannot intercept events without safe termination path.
- ProfileService: atomic, versioned configuration; profile switch unregisters obsolete bindings before registering new ones.

## Cross-module policy
One-way dependencies: UI -> feature modules -> core protocols -> platform adapters. No module may independently install a global tap or reposition windows behind WindowActionService. UI reacts to published state. All adapters are mockable for CI.

## Failure semantics
Return typed outcomes: success, permissionDenied, staleWindow, unsupportedOperation, timeout, displayUnavailable, conflict, internalFailure. Never crash or silently retry indefinitely. Log only non-sensitive diagnostics by default.
