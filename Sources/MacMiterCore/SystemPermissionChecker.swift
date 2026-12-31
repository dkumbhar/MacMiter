import ApplicationServices
import CoreGraphics
import ScreenCaptureKit

/// Real OS permission checks using public APIs only. Never fakes a result.
public struct SystemPermissionChecker: PermissionChecking {
    public init() {}

    public func isGranted(_ kind: PermissionKind) -> Bool {
        switch kind {
        case .accessibility:
            // AXIsProcessTrusted() caches the permission state at startup.
            // Calling AXIsProcessTrustedWithOptions with prompt: false forces macOS to query the live TCC database.
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": false] as CFDictionary)
        case .screenRecording:
            CGPreflightScreenCaptureAccess()
        }
    }

    public func requestPrompt(_ kind: PermissionKind) {
        switch kind {
        case .accessibility:
            // Literal key: `kAXTrustedCheckOptionPrompt` is a global var, rejected by Swift 6 concurrency checks.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenRecording:
            // CGRequestScreenCaptureAccess shows its prompt only once per app identity and afterwards returns
            // silently, without listing the app in System Settings. Asking ScreenCaptureKit for shareable
            // content is the documented way to register the app under Screen Recording so the user can
            // turn it on. The result is discarded: nothing is captured, and no window data is kept or logged.
            guard !CGRequestScreenCaptureAccess() else { return }
            Task.detached(priority: .userInitiated) {
                _ = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            }
        }
    }
}
