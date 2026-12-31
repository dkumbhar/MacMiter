import AppKit
import ApplicationServices

/// Accessibility-backed window mutations. Public APIs only; every call is bounded by the messaging timeout.
/// Exercised by compile and smoke tests only. Behavior against real apps needs Accessibility permission.
extension SystemWindowSource: WindowMutating {
    public func setFrame(_ frame: CGRect, of token: WindowToken) async -> WindowActionResult {
        guard let element = element(for: token) else { return .staleWindow }
        let box = UncheckedSendable(element)
        return await runOnQueue(for: token.pid) {
            // Size, position, size again: the first size can be clamped by the old display, and some
            // apps only honor the final size after the move.
            var size = frame.size
            var origin = frame.origin
            guard let sizeValue = AXValueCreate(.cgSize, &size), let pointValue = AXValueCreate(.cgPoint, &origin)
            else { return .internalFailure }
            for step in [(kAXSizeAttribute, sizeValue), (kAXPositionAttribute, pointValue), (kAXSizeAttribute, sizeValue)] {
                let error = AXUIElementSetAttributeValue(box.value, step.0 as CFString, step.1)
                if error != .success { return AXErrorMapping.actionResult(error) }
            }
            return .success
        }
    }

    public func focus(_ token: WindowToken) async -> WindowActionResult {
        guard let element = element(for: token) else { return .staleWindow }
        let box = UncheckedSendable(element)
        return await runOnQueue(for: token.pid) {
            var pid: pid_t = 0
            let pidError = AXUIElementGetPid(box.value, &pid)
            if pidError != .success { return AXErrorMapping.actionResult(pidError) }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, SystemWindowSource.messagingTimeout)
            // Restore a minimized window first, then bring the app and window forward via Accessibility.
            _ = AXUIElementSetAttributeValue(box.value, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            let front = AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            let raise = AXUIElementPerformAction(box.value, kAXRaiseAction as CFString)
            return AXErrorMapping.actionResult(raise == .success ? front : raise)
        }
    }

    public func close(_ token: WindowToken) async -> WindowActionResult {
        guard let element = element(for: token) else { return .staleWindow }
        let box = UncheckedSendable(element)
        return await runOnQueue(for: token.pid) {
            var button: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(box.value, kAXCloseButtonAttribute as CFString, &button)
            guard error == .success, let ref = button, CFGetTypeID(ref) == AXUIElementGetTypeID() else {
                return error == .success ? .unsupportedOperation : AXErrorMapping.actionResult(error)
            }
            let buttonElement = unsafeDowncast(ref, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(buttonElement, SystemWindowSource.messagingTimeout)
            let press = AXUIElementPerformAction(buttonElement, kAXPressAction as CFString)
            return AXErrorMapping.actionResult(press)
        }
    }

    private func runOnQueue(for pid: pid_t, _ work: @escaping @Sendable () -> WindowActionResult) async -> WindowActionResult {
        await withCheckedContinuation { continuation in
            queue(for: pid).async { continuation.resume(returning: work()) }
        }
    }
}
