import ApplicationServices

enum AXErrorMapping {
    /// Windows query. `.noValue`/unsupported attribute mean "this app exposes no windows", not a failure.
    static func queryError(_ error: AXError) -> WindowQueryError? {
        switch error {
        case .success, .noValue, .attributeUnsupported: nil
        case .apiDisabled, .notImplemented: .permissionDenied
        case .invalidUIElement: .appGone
        case .cannotComplete: .timeout
        default: .failure
        }
    }

    /// Mutation outcome for `WindowActionService`.
    static func actionResult(_ error: AXError) -> WindowActionResult {
        switch error {
        case .success: .success
        case .apiDisabled: .permissionDenied
        case .invalidUIElement: .staleWindow
        case .cannotComplete: .timeout
        case .attributeUnsupported, .actionUnsupported, .notImplemented, .noValue, .illegalArgument:
            .unsupportedOperation
        default: .internalFailure
        }
    }
}
