/// Typed outcome of every window mutation (ARCHITECTURE.md, "Failure semantics"). Operations never crash and
/// never retry indefinitely; the caller decides what to tell the user.
public enum WindowActionResult: Equatable, Sendable {
    case success
    case permissionDenied
    case staleWindow
    case unsupportedOperation
    case timeout
    case displayUnavailable
    case conflict
    case internalFailure
}
