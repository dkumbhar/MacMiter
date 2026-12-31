/// Wraps a value that is thread-safe in practice but not annotated as `Sendable` by the SDK
/// (notification tokens, AX/CF objects). Use only where the access pattern is documented as safe.
struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}
